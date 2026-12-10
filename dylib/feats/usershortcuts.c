// Non-Steam shortcuts
#include "usershortcuts.h"
#include "../core/macho.h"
#include "../resolver/anchor.h"
#include "../util/a64.h"
#include "../util/log.h"
#include "../util/ptr.h"

#include <mach/mach.h>
#include <stdatomic.h>
#include <stddef.h>
#include <string.h>
#include <strings.h>

#define SHORTCUTS_TYPE  "14CUserShortcuts"

#define USER_SCAN_SPAN  0x10000
#define SCAN_CHUNK      0x1000

// CUtlRBTree node links, -1 for none.
#define NODE_LEFT_OFF   0
#define NODE_RIGHT_OFF  4
#define NODE_NONE       (-1)
#define TREE_DEPTH_MAX  64

// Set on every shortcut appid.
#define SHORTCUT_APPID_BIT  0x80000000u

#define SHORTCUT_SPAN  0x100

#define PROBE_SPAN   0x180
#define NOTIFY_SPAN  0x40
#define NO_REG       32
#define MOV_W0_1     0x52800020u

typedef struct {
    uint32_t root;
    uint32_t nodes;
    uint32_t stride;
    uint32_t key;
    uint32_t value;
    uint32_t exe;
    uint32_t remote;
} layout_t;

static layout_t g_layout;
static int g_have_layout;
static uintptr_t g_vptr;
static _Atomic uint32_t g_shortcuts_off;
static _Atomic uintptr_t g_scan_missed;  // CUser the last scan came up empty on

// Whether a shortcut belongs to Steam Remote Play is the first field the
// "shortcut changed" event at the end of SetShortcutExe reads.
#if defined(__x86_64__)
// Minimal ModRM/SIB decoding for the shapes the x86_64 walk reads: a plain
// [reg+disp] operand or a [base+index+disp] tree-node operand (scale 0).
struct x86m {
    int rex, reg, base, index, disp, len, sib;
};

static int x86_dec(const uint8_t *p, const uint8_t *end, uint8_t op, struct x86m *m) {
    const uint8_t *q = p;
    int rex = 0;
    if (q < end && (*q & 0xF0) == 0x40) rex = *q++;
    if (q >= end || *q != op) return 0;
    q++;
    if (q >= end) return 0;
    uint8_t modrm = *q++;
    int mod = modrm >> 6;
    if (mod == 3) return 0;
    int rm = modrm & 7;
    m->sib = (rm == 4);
    m->index = -1;
    if (m->sib) {
        if (q >= end) return 0;
        uint8_t sib = *q++;
        if ((sib >> 6) != 0) return 0;  // scale 0 only: the index is unscaled here
        m->index = ((sib >> 3) & 7) | ((rex & 2) ? 8 : 0);
        m->base  = (sib & 7) | ((rex & 1) ? 8 : 0);
        if (mod == 0 && (sib & 7) == 5) return 0;  // disp32, no base
    } else {
        if (mod == 0 && rm == 5) return 0;  // RIP-relative
        m->base = rm | ((rex & 1) ? 8 : 0);
    }
    int32_t disp = 0;
    if (mod == 1) {
        if (q >= end) return 0;
        disp = (int8_t)*q++;
    } else if (mod == 2) {
        if (q + 4 > end) return 0;
        memcpy(&disp, q, 4);
        q += 4;
    }
    m->rex   = rex;
    m->reg   = ((modrm >> 3) & 7) | ((rex & 4) ? 8 : 0);
    m->disp  = disp;
    m->len   = (int)(q - p);
    return 1;
}
#endif

// Whether a shortcut belongs to Steam Remote Play is the first field the
// "shortcut changed" event at the end of SetShortcutExe reads.
static int probe_remote(uintptr_t notify, uint32_t *off) {
#if defined(__x86_64__)
    // cmp qword ptr [rsi+#off],0: REX.W 83 /7, base rsi, imm8 0.
    const uint8_t *p = (const uint8_t *)notify;
    for (int i = 0; i + 4 <= NOTIFY_SPAN; i++) {
        const uint8_t *q = p + i;
        if ((q[0] & 0xF8) != 0x48 || (q[0] & 1) || q[1] != 0x83) continue;
        uint8_t modrm = q[2];
        if (((modrm >> 3) & 7) != 7 || (modrm & 7) != 6) continue;
        int mod = modrm >> 6;
        if (mod == 1 && q[4] == 0) { *off = (uint32_t)(int8_t)q[3]; return 1; }
        if (mod == 2) {
            int32_t d;
            memcpy(&d, q + 3, 4);
            if (q[7] == 0) { *off = (uint32_t)d; return 1; }
        }
    }
    return 0;
#else
    for (uintptr_t pc = notify; pc < notify + NOTIFY_SPAN; pc += 4) {
        uint32_t rn, rt;
        if (a64_ldr_uimm(*(const uint32_t *)pc, 1, &rn, &rt, off) && rn == 1) return 1;
    }
    return 0;
#endif
}
#if defined(__x86_64__)
static int probe_layout_x86(uintptr_t fn, uintptr_t text, size_t text_sz) {
    if (!fn) return 0;
    const uint8_t *p = (const uint8_t *)fn;
    const uint8_t *end = p + PROBE_SPAN;
    layout_t l = {0};
    int this_alias = -1, idx = NO_REG, nodes_reg = NO_REG, value_reg = NO_REG;
    int have_root = 0, have_key = 0, have_exe = 0;
    uintptr_t notify = 0, last_call = 0;
    const uint8_t *pending = NULL;

    for (const uint8_t *q = p; q < end; q++) {
        struct x86m m;
        // mov reg,rdi parks `this` (REX.W 89 /r, mod 3, reg field is rdi).
        if (this_alias < 0 && (*q & 0xF8) == 0x48 && q + 3 <= end && q[1] == 0x89 &&
            (q[2] >> 6) == 3 && ((q[2] >> 3) & 7) == 7) {
            int dst = (q[2] & 7) | ((*q & 1) ? 8 : 0);
            if (dst != 7) this_alias = dst;
            continue;
        }
        if (!have_root && x86_dec(q, end, 0x8B, &m) && !(m.rex & 8) && !m.sib &&
            (m.base == 7 || m.base == this_alias)) {
            l.root = (uint32_t)m.disp;
            idx = m.reg;
            have_root = 1;
        } else if (nodes_reg == NO_REG && x86_dec(q, end, 0x8B, &m) && (m.rex & 8) && !m.sib &&
                   (m.base == 7 || m.base == this_alias)) {
            l.nodes = (uint32_t)m.disp;
            nodes_reg = m.reg;
        } else if (l.stride == 0 && idx != NO_REG && (*q & 0xF8) == 0x48 &&
                   q + 4 <= end && q[1] == 0xC1 && (q[2] >> 6) == 3 &&
                   ((q[2] >> 3) & 7) == 4 &&
                   ((q[2] & 7) | ((*q & 1) ? 8 : 0)) == idx && q[3] < 7) {
            l.stride = 1u << q[3];  // shl idx,log2(stride)
        } else if (nodes_reg != NO_REG && !have_key &&
                   (x86_dec(q, end, 0x8B, &m) || x86_dec(q, end, 0x3B, &m) || x86_dec(q, end, 0x39, &m)) &&
                   m.sib && m.base == nodes_reg && m.index == idx) {
            l.key = (uint32_t)m.disp;
            have_key = 1;
        } else if (nodes_reg != NO_REG && value_reg == NO_REG &&
                   x86_dec(q, end, 0x8B, &m) && (m.rex & 8) &&
                   m.sib && m.base == nodes_reg && m.index == idx) {
            l.value = (uint32_t)m.disp;
            value_reg = m.reg;
        } else if (value_reg != NO_REG && !have_exe &&
                   x86_dec(q, end, 0x8D, &m) && (m.rex & 8) && m.reg == 7 && !m.sib &&
                   m.base == value_reg) {
            l.exe = (uint32_t)m.disp;
            have_exe = 1;
        } else if (have_exe && pending && q > pending + 16) {
            pending = NULL;
        }
        if (have_exe && !notify) {
            // The changed-event call takes the shortcut in rsi: mov rsi,value_reg
            // then E8. Fallback: the last call before `mov edi,1`.
            if ((*q & 0xF8) == 0x48 && q + 3 <= end && q[1] == 0x89 && (q[2] >> 6) == 3 &&
                ((((q[2] >> 3) & 7) | ((*q & 4) ? 8 : 0)) == value_reg) &&
                ((q[2] & 7) | ((*q & 1) ? 8 : 0)) == 6)
                pending = q;
            else if (*q == 0xE8 && q + 5 <= end) {
                int32_t rel;
                memcpy(&rel, q + 1, 4);
                if (pending) { notify = (uintptr_t)(q + 5) + (intptr_t)rel; break; }
                last_call = (uintptr_t)(q + 5) + (intptr_t)rel;
            } else if (*q == 0xBF && q + 5 <= end && q[1] == 1 && q[2] == 0 && q[3] == 0 && q[4] == 0) {
                notify = last_call;
                break;
            }
        }
    }

    if (notify < text || notify + NOTIFY_SPAN > text + text_sz)
        notify = 0;
    if (!have_root || !have_key || !have_exe || !notify || !probe_remote(notify, &l.remote)) {
        NP_WARN("np_usershortcuts_bind: 0x%lx does not read like SetShortcutExe "
                "(root %d key %d exe %d notify 0x%lx)", (unsigned long)fn,
                have_root, have_key, have_exe, (unsigned long)notify);
        return 0;
    }
    if (l.stride < 16 || l.stride > 64 || l.key + 4 > l.stride || l.value + 8 > l.stride) {
        NP_ERR("np_usershortcuts_bind: node stride %u key 0x%x value 0x%x do not fit "
               "a tree node", l.stride, l.key, l.value);
        return 0;
    }
    if (l.exe + 8 > SHORTCUT_SPAN || l.remote + 8 > SHORTCUT_SPAN) {
        NP_ERR("np_usershortcuts_bind: exe 0x%x remote 0x%x lie past a shortcut",
               l.exe, l.remote);
        return 0;
    }

    g_layout = l;
    g_have_layout = 1;
    NP_LOG("np_usershortcuts_bind: root 0x%x nodes 0x%x stride %u key 0x%x value 0x%x "
           "exe 0x%x remote 0x%x", l.root, l.nodes, l.stride, l.key, l.value, l.exe, l.remote);
    return 1;
}
#endif

static int probe_layout(uintptr_t set_shortcut_exe, uintptr_t text, size_t text_sz) {
#if defined(__x86_64__)
    return probe_layout_x86(set_shortcut_exe, text, text_sz);
#else
    if (!set_shortcut_exe) return 0;

    layout_t l = {0};
    uint32_t nodes_reg = NO_REG, node_reg = NO_REG, value_reg = NO_REG;
    int have_root = 0, have_key = 0, have_exe = 0;
    uintptr_t last_bl = 0, notify = 0;

    for (uintptr_t pc = set_shortcut_exe; pc < set_shortcut_exe + PROBE_SPAN; pc += 4) {
        uint32_t w = *(const uint32_t *)pc, rd, rn, rt, imm;

        if (!have_root && a64_ldr_uimm(w, 0, &rn, &rt, &imm) && rn == 0) {
            l.root = imm;
            have_root = 1;
        } else if (nodes_reg == NO_REG && a64_ldr_uimm(w, 1, &rn, &rt, &imm) && rn == 0) {
            l.nodes = imm;
            nodes_reg = rt;
        } else if (node_reg == NO_REG && nodes_reg != NO_REG &&
                   a64_add_lsl(w, &rd, &rn, &imm) && rn == nodes_reg) {
            l.stride = imm < 32 ? 1u << imm : 0;
            node_reg = rd;
        } else if (node_reg != NO_REG && !have_key &&
                   a64_ldr_uimm(w, 0, &rn, &rt, &imm) && rn == node_reg) {
            l.key = imm;
            have_key = 1;
        } else if (node_reg != NO_REG && value_reg == NO_REG &&
                   a64_ldr_uimm(w, 1, &rn, &rt, &imm) && rn == node_reg) {
            l.value = imm;
            value_reg = rt;
        } else if (value_reg != NO_REG && !have_exe &&
                   a64_add_imm(w, &rd, &rn, &imm) && rd == 0 && rn == value_reg) {
            l.exe = imm;
            have_exe = 1;
        } else if (have_exe && w == MOV_W0_1) {
            notify = last_bl;
            break;
        } else if (have_exe) {
            a64_bl(pc, w, &last_bl);
        }
    }

    if (notify < text || notify + NOTIFY_SPAN > text + text_sz)
        notify = 0;
    if (!have_root || !have_key || !have_exe || !notify || !probe_remote(notify, &l.remote)) {
        NP_WARN("np_usershortcuts_bind: 0x%lx does not read like SetShortcutExe "
                "(root %d key %d exe %d notify 0x%lx)", (unsigned long)set_shortcut_exe,
                have_root, have_key, have_exe, (unsigned long)notify);
        return 0;
    }
    if (l.stride < 16 || l.stride > 64 || l.key + 4 > l.stride || l.value + 8 > l.stride) {
        NP_ERR("np_usershortcuts_bind: node stride %u key 0x%x value 0x%x do not fit "
               "a tree node", l.stride, l.key, l.value);
        return 0;
    }
    if (l.exe + 8 > SHORTCUT_SPAN || l.remote + 8 > SHORTCUT_SPAN) {
        NP_ERR("np_usershortcuts_bind: exe 0x%x remote 0x%x lie past a shortcut",
               l.exe, l.remote);
        return 0;
    }

    g_layout = l;
    g_have_layout = 1;
    NP_LOG("np_usershortcuts_bind: root 0x%x nodes 0x%x stride %u key 0x%x value 0x%x "
           "exe 0x%x remote 0x%x", l.root, l.nodes, l.stride, l.key, l.value, l.exe, l.remote);
    return 1;
#endif
}

int np_usershortcuts_bind(const struct mach_header_64 *mh, intptr_t slide,
                          uintptr_t set_shortcut_exe) {
    uintptr_t text = 0;
    size_t text_sz = 0;
    if (mh && set_shortcut_exe &&
        np_get_section_containing(mh, slide, set_shortcut_exe, &text, &text_sz) == 0)
        g_vptr = np_rtti_vptr(mh, slide, text, text_sz, SHORTCUTS_TYPE);
    if (!g_vptr)
        NP_WARN("np_usershortcuts_bind: no %s vtable", SHORTCUTS_TYPE);

    return probe_layout(set_shortcut_exe, text, text_sz) && g_vptr;
}

// The scan runs past the end of CUser, so a plain load could crash.
static uint32_t find_shortcuts_off(uintptr_t user) {
    uint8_t chunk[SCAN_CHUNK];
    for (uint32_t base = 0; base < USER_SCAN_SPAN; base += SCAN_CHUNK) {
        vm_size_t got = 0;
        if (vm_read_overwrite(mach_task_self(), (vm_address_t)(user + base), SCAN_CHUNK,
                              (vm_address_t)chunk, &got) != KERN_SUCCESS)
            return 0;
        for (uint32_t i = 0; i + sizeof(uintptr_t) <= got; i += sizeof(uintptr_t)) {
            uintptr_t v;
            memcpy(&v, chunk + i, sizeof(v));
            if (v == g_vptr) return base + i;
        }
    }
    return 0;
}

static const uint8_t *user_shortcuts(const void *user) {
    if (!np_plausible_ptr((uint64_t)(uintptr_t)user)) return NULL;

    uint32_t off = atomic_load(&g_shortcuts_off);
    if (!off) {
        if (atomic_load(&g_scan_missed) == (uintptr_t)user) return NULL;
        off = find_shortcuts_off((uintptr_t)user);
        if (!off) {
            atomic_store(&g_scan_missed, (uintptr_t)user);
            NP_ERR("np_usershortcuts_runs_exe: no CUserShortcuts within 0x%x of CUser %p; "
                   "Windows shortcuts keep no default tool", USER_SCAN_SPAN, user);
            return NULL;
        }
        atomic_store(&g_shortcuts_off, off);
        NP_LOG("np_usershortcuts_runs_exe: CUserShortcuts at CUser+0x%x", off);
    }

    const uint8_t *shortcuts = (const uint8_t *)user + off;
    if (*(const uintptr_t *)shortcuts != g_vptr) return NULL;
    return shortcuts;
}

static void bad_table(const char *what, uint64_t v) {
    static const char once = 0;
    if (np_log_first_hit(&once, 0))
        NP_ERR("np_usershortcuts_runs_exe: %s 0x%llx is not one this reads; "
               "Windows shortcuts keep no default tool", what, (unsigned long long)v);
}

static const uint8_t *find_shortcut(const uint8_t *shortcuts, uint32_t appid) {
    const uint8_t *nodes = *(const uint8_t *const *)(shortcuts + g_layout.nodes);
    if (!np_plausible_ptr((uint64_t)(uintptr_t)nodes)) {
        bad_table("node array", (uint64_t)(uintptr_t)nodes);
        return NULL;
    }

    int32_t i = *(const int32_t *)(shortcuts + g_layout.root);
    for (int depth = 0; i != NODE_NONE; depth++) {
        if (i < 0 || depth == TREE_DEPTH_MAX) {
            bad_table("node index", (uint32_t)i);
            return NULL;
        }
        const uint8_t *node = nodes + (size_t)i * g_layout.stride;
        uint32_t key = *(const uint32_t *)(node + g_layout.key);
        if (key == appid) {
            uint64_t shortcut = *(const uint64_t *)(node + g_layout.value);
            if (np_plausible_ptr(shortcut)) return (const uint8_t *)(uintptr_t)shortcut;
            bad_table("shortcut", shortcut);
            return NULL;
        }
        i = *(const int32_t *)(node + (key > appid ? NODE_LEFT_OFF : NODE_RIGHT_OFF));
    }
    return NULL;
}

bool np_usershortcuts_runs_exe(const void *user, uint32_t appid) {
    if (!(appid & SHORTCUT_APPID_BIT) || !g_have_layout || !g_vptr)
        return false;

    const uint8_t *shortcuts = user_shortcuts(user);
    if (!shortcuts) return false;

    const uint8_t *shortcut = find_shortcut(shortcuts, appid);
    if (!shortcut) return false;

    if (*(const uint64_t *)(shortcut + g_layout.remote) != 0) return false;

    const char *exe = *(const char *const *)(shortcut + g_layout.exe);
    if (!exe) return false;
    if (!np_plausible_addr((uint64_t)(uintptr_t)exe)) {
        bad_table("exe string", (uint64_t)(uintptr_t)exe);
        return false;
    }
    if (!*exe) return false;

    // Steam quotes a path picked with Browse.
    const char *dot = strrchr(exe, '.');
    return dot && (strcasecmp(dot + 1, "exe") == 0 || strcasecmp(dot + 1, "exe\"") == 0);
}
