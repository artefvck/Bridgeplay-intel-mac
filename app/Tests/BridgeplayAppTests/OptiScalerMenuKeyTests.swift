import Foundation
import Testing

@testable import BridgeplayApp

@Suite("OptiScaler menu key preference")
struct OptiScalerMenuKeyTests {

    private func freshDefaults() -> UserDefaults {
        let suite = "bridgeplay-opti-menu-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("Unset preference defaults to Home; explicit picks round-trip")
    func defaultsAndRoundTrip() {
        let defaults = freshDefaults()
        #expect(OptiScalerMenuKey.current(defaults: defaults) == .home)
        OptiScalerMenuKey.set(.insert, defaults: defaults)
        #expect(OptiScalerMenuKey.current(defaults: defaults) == .insert)
        OptiScalerMenuKey.set(.f9, defaults: defaults)
        #expect(OptiScalerMenuKey.current(defaults: defaults) == .f9)
    }

    @Test("VK codes render as the ini hex values OptiScaler expects")
    func iniValues() {
        #expect(OptiScalerMenuKey.insert.iniValue == "0x2D")
        #expect(OptiScalerMenuKey.home.iniValue == "0x24")
        #expect(OptiScalerMenuKey.f12.iniValue == "0x7B")
    }

    @Test("Generated ini carries the chosen key, not a hardcoded one")
    func generatedINIUsesKey() {
        #expect(OptiScalerInstaller.generatedINI(menuKey: .f9).contains("ShortcutKey=0x78"))
        #expect(OptiScalerInstaller.generatedINI(menuKey: .insert).contains("ShortcutKey=0x2D"))
        #expect(OptiScalerInstaller.generatedINI(menuKey: .home).contains("ShortcutKey=0x24"))
    }

    @Test("Rewriting the staged ini applies the current preference")
    func rewriteStagedINI() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "bridgeplay-opti-rewrite-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ini = dir.appending(path: OptiScalerInstaller.iniFile)
        try Data("stale".utf8).write(to: ini)
        let defaults = freshDefaults()
        OptiScalerMenuKey.set(.f12, defaults: defaults)
        UserDefaults.standard.set(OptiScalerMenuKey.f12.rawValue, forKey: OptiScalerMenuKey.defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: OptiScalerMenuKey.defaultsKey) }
        OptiScaler.rewriteStagedINI(in: dir)
        let text = try String(contentsOf: ini, encoding: .utf8)
        #expect(text.contains("ShortcutKey=0x7B"))
        #expect(text.contains("[Menu]"))
    }
}
