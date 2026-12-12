// Per-game OptiScaler install: places the staged payload next to the game's
// real exe under a proxy slot DLL name (winmm/version/dxgi/...), backing up
// any incumbent file in that slot first. Removal restores the backup only if
// the slot file is still exactly what was installed — a game update that
// touched it is reported, never clobbered. Frame generation stays off.

import Foundation

enum OptiScalerSlot: String, CaseIterable, Sendable {
    case winmm
    case version
    case dxgi
    case d3d12
    case winhttp

    var dllName: String { "\(rawValue).dll" }
}

enum OptiScalerState: Equatable, Sendable {
    case missing
    case installed(slot: OptiScalerSlot)
    case conflict(slot: OptiScalerSlot)
}

enum OptiScalerRemoveOutcome: Equatable, Sendable {
    case notInstalled
    case removed
    case restoredBackup
    case refusedModified
}

enum OptiScalerInstaller {

    static let proxyFile = "OptiScaler.dll"
    static let iniFile = "OptiScaler.ini"

    // Support files (everything staged except the proxy itself and the ini
    // template): copied next to the exe, removed on uninstall.
    static var supportFiles: [String] {
        OptiScaler.current.files.keys.filter { $0 != proxyFile && $0 != iniFile }.sorted()
    }

    // Where the real exe lives: an Unreal layout keeps it in a Binaries/Win64
    // folder below the Steam root; anything else runs from the root itself.
    static func exeDir(gameDir: URL) -> URL {
        let fm = FileManager.default
        var win64Dirs: [URL] = []
        if let enumerator = fm.enumerator(
            at: gameDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                if url.lastPathComponent == "Win64",
                   url.deletingLastPathComponent().lastPathComponent == "Binaries" {
                    win64Dirs.append(url)
                    enumerator.skipDescendants()
                }
            }
        }
        for dir in win64Dirs.sorted(by: { $0.path(percentEncoded: false) < $1.path(percentEncoded: false) }) {
            var hasExe = false
            if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                hasExe = entries.contains { $0.pathExtension.lowercased() == "exe" }
            }
            if hasExe { return dir }
        }
        return gameDir
    }

    // COFF machine of a PE image (0x8664 x86-64, 0x014c i386), nil if not a PE.
    static func peMachine(of exe: URL) -> UInt16? {
        guard let head = try? Data(contentsOf: exe, options: .mappedIfSafe),
              head.count > 0x40, head[0] == 0x4d, head[1] == 0x5a else { return nil }
        let peOff = Int(head[0x3c]) | Int(head[0x3d]) << 8 | Int(head[0x3e]) << 16 | Int(head[0x3f]) << 24
        guard peOff > 0, peOff + 6 <= head.count,
              head[peOff] == 0x50, head[peOff + 1] == 0x45, head[peOff + 2] == 0, head[peOff + 3] == 0
        else { return nil }
        return UInt16(head[peOff + 4]) | UInt16(head[peOff + 5]) << 8
    }

    static func isSupportedExe(_ exe: URL) -> Bool {
        peMachine(of: exe) == 0x8664
    }

    static func state(exeDir: URL, key: String, backups: URL) -> OptiScalerState {
        if let meta = readMeta(key: key, backups: backups) {
            let slotFile = exeDir.appending(path: meta.slot.dllName)
            if Digest.sha256IfPresent(slotFile) == meta.installedHash {
                return .installed(slot: meta.slot)
            }
        }
        let pinnedHash = OptiScaler.current.files[proxyFile]
        for slot in OptiScalerSlot.allCases {
            let file = exeDir.appending(path: slot.dllName)
            guard let hash = Digest.sha256IfPresent(file) else { continue }
            return hash == pinnedHash ? .installed(slot: slot) : .conflict(slot: slot)
        }
        return .missing
    }

    static func install(exeDir: URL, slot: OptiScalerSlot, key: String, payload: URL, backups: URL) throws {
        let fm = FileManager.default
        let proxySource = payload.appending(path: proxyFile)
        guard let proxyHash = Digest.sha256IfPresent(proxySource) else {
            throw StepFailure(step: OptiScaler.step, detail: "\(proxyFile) is not staged; install OptiScaler first.")
        }
        let slotFile = exeDir.appending(path: slot.dllName)
        let existingMeta = readMeta(key: key, backups: backups)
        var incumbentHash: String?
        if let existingMeta, existingMeta.slot == slot {
            incumbentHash = existingMeta.incumbentHash
        } else if let hash = Digest.sha256IfPresent(slotFile), hash != proxyHash {
            incumbentHash = hash
            let backup = backupFile(slot: slot, key: key, backups: backups)
            try fm.createDirectory(at: backups, withIntermediateDirectories: true)
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: slotFile, to: backup)
        }

        try fm.createDirectory(at: exeDir, withIntermediateDirectories: true)
        for name in supportFiles {
            let source = payload.appending(path: name)
            guard fm.fileExists(atPath: source.path(percentEncoded: false)) else { continue }
            let destination = exeDir.appending(path: name)
            try? fm.removeItem(at: destination)
            try fm.copyItem(at: source, to: destination)
        }
        try? fm.removeItem(at: slotFile)
        try fm.copyItem(at: proxySource, to: slotFile)
        try generatedINI().write(to: exeDir.appending(path: iniFile), atomically: true, encoding: .utf8)
        try writeMeta(Meta(slot: slot, installedHash: proxyHash, incumbentHash: incumbentHash),
                      key: key, backups: backups)
    }

    static func remove(exeDir: URL, key: String, backups: URL) throws -> OptiScalerRemoveOutcome {
        let fm = FileManager.default
        let meta: Meta
        if let existing = readMeta(key: key, backups: backups) {
            meta = existing
        } else if case .installed(let slot) = state(exeDir: exeDir, key: key, backups: backups),
                  let pinned = OptiScaler.current.files[proxyFile] {
            meta = Meta(slot: slot, installedHash: pinned, incumbentHash: nil)
        } else {
            return .notInstalled
        }

        let slotFile = exeDir.appending(path: meta.slot.dllName)
        guard Digest.sha256IfPresent(slotFile) == meta.installedHash else {
            return .refusedModified
        }

        for name in supportFiles {
            try? fm.removeItem(at: exeDir.appending(path: name))
        }
        try? fm.removeItem(at: exeDir.appending(path: iniFile))
        try? fm.removeItem(at: slotFile)

        let outcome: OptiScalerRemoveOutcome
        if meta.incumbentHash != nil {
            let backup = backupFile(slot: meta.slot, key: key, backups: backups)
            guard fm.fileExists(atPath: backup.path(percentEncoded: false)) else {
                throw StepFailure(
                    step: OptiScaler.step,
                    detail: "The backed-up \(meta.slot.dllName) for this game is missing; not removing OptiScaler."
                )
            }
            try fm.copyItem(at: backup, to: slotFile)
            outcome = .restoredBackup
        } else {
            outcome = .removed
        }
        try? fm.removeItem(at: backupFile(slot: meta.slot, key: key, backups: backups))
        try? fm.removeItem(at: metaFile(key: key, backups: backups))
        return outcome
    }

    // Tuned for this stack: upscaler auto (DLSS/XeSS requests fall back to
    // FSR/XeSS), frame generation explicitly off, normal logging. The ini
    // template staged from upstream is reference only; this is what ships.
    static func generatedINI(menuKey: OptiScalerMenuKey = .current()) -> String {
        """
        ; Generated by Bridgeplay for OptiScaler \(OptiScaler.current.name).
        ; Frame generation stays off: its present-path hooks are unproven
        ; under Metal translation (DXMT/D3DMetal). Re-enable per game in the
        ; OptiScaler menu (Home) at your own risk.
        [Upscalers]
        Dx11Upscaler=auto
        Dx12Upscaler=auto
        VulkanUpscaler=auto

        [FrameGen]
        Enabled=false
        FGInput=nofg
        FGOutput=nofg

        [Log]
        LogLevel=auto

        [Menu]
        ; Mac keyboards have no Insert key: Home is fn+Left Arrow there.
        ShortcutKey=\(menuKey.iniValue)
        """
    }

    // What's wrong, in the order a user would fix it: payload unstaged,
    // slot occupied by something else, or installed files tampered with.
    // Empty when the install is healthy (or simply not installed).
    static func doctor(exeDir: URL, key: String, payload: URL, backups: URL) -> [String] {
        var problems: [String] = []
        let payloadProblems = OptiScaler.problems(in: payload)
        if !payloadProblems.isEmpty {
            problems.append(
                "OptiScaler payload is incomplete (\(payloadProblems.count) file(s) missing or mismatched); download it again from the Status page.")
        }
        switch state(exeDir: exeDir, key: key, backups: backups) {
        case .missing:
            break
        case .installed(let slot):
            if readMeta(key: key, backups: backups) == nil {
                problems.append(
                    "\(slot.dllName) matches OptiScaler but has no install record; removing it will not restore anything.")
            }
            for name in supportFiles where Digest.sha256IfPresent(exeDir.appending(path: name)) == nil {
                problems.append("\(name) is missing next to the game; reinstall OptiScaler for this game.")
                break
            }
        case .conflict(let slot):
            problems.append(
                "\(slot.dllName) already exists and is not OptiScaler; installing backs it up first.")
        }
        return problems
    }

    // MARK: - Backup records

    private struct Meta {
        var slot: OptiScalerSlot
        var installedHash: String
        var incumbentHash: String?
    }

    private static func metaFile(key: String, backups: URL) -> URL {
        backups.appending(path: "optiscaler-\(key).meta")
    }

    private static func backupFile(slot: OptiScalerSlot, key: String, backups: URL) -> URL {
        backups.appending(path: "optiscaler-\(key)-\(slot.rawValue).dll.bak")
    }

    private static func readMeta(key: String, backups: URL) -> Meta? {
        guard let text = try? String(contentsOf: metaFile(key: key, backups: backups), encoding: .utf8) else {
            return nil
        }
        var slot: OptiScalerSlot?
        var installed: String?
        var incumbent: String?
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "slot": slot = OptiScalerSlot(rawValue: String(parts[1]))
            case "installed": installed = String(parts[1])
            case "incumbent": incumbent = parts[1].isEmpty ? nil : String(parts[1])
            default: break
            }
        }
        guard let slot, let installed else { return nil }
        return Meta(slot: slot, installedHash: installed, incumbentHash: incumbent)
    }

    private static func writeMeta(_ meta: Meta, key: String, backups: URL) throws {
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let text = "slot=\(meta.slot.rawValue)\ninstalled=\(meta.installedHash)\nincumbent=\(meta.incumbentHash ?? "")\n"
        try text.write(to: metaFile(key: key, backups: backups), atomically: true, encoding: .utf8)
    }
}
// The in-game menu key OptiScaler listens for (VK codes). Hardware keyboards
// vary: full boards have Insert, compact Mac keyboards do not (Home is
// fn+Left Arrow there), so this is a user preference (Status page), never a
// hardcoded constant. Default: Home.
enum OptiScalerMenuKey: Int, CaseIterable, Sendable {
    case insert = 0x2D
    case home = 0x24
    case end = 0x23
    case pageUp = 0x21
    case pageDown = 0x22
    case f9 = 0x78
    case f10 = 0x79
    case f12 = 0x7B

    static let defaultsKey = "OptiScalerMenuKey"

    var label: String {
        switch self {
        case .insert: String(localized: "Insert")
        case .home: String(localized: "Home (fn+←)")
        case .end: String(localized: "End (fn+→)")
        case .pageUp: String(localized: "Page Up")
        case .pageDown: String(localized: "Page Down")
        case .f9: "F9"
        case .f10: "F10"
        case .f12: "F12"
        }
    }

    var iniValue: String { String(format: "0x%02X", rawValue) }

    static func current(defaults: UserDefaults = .standard) -> OptiScalerMenuKey {
        OptiScalerMenuKey(rawValue: defaults.integer(forKey: defaultsKey)) ?? .home
    }

    static func set(_ key: OptiScalerMenuKey, defaults: UserDefaults = .standard) {
        defaults.set(key.rawValue, forKey: defaultsKey)
    }
}

