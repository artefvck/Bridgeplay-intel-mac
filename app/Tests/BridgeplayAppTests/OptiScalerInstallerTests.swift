import Foundation
import Testing

@testable import BridgeplayApp

@Suite("OptiScaler per-game installer")
struct OptiScalerInstallerTests {

    private func makeFixture() throws -> (root: URL, gameDir: URL, payload: URL, backups: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "bridgeplay-opti-inst-\(UUID().uuidString)")
        let gameDir = root.appending(path: "game")
        let payload = root.appending(path: "payload")
        let backups = root.appending(path: "backups")
        for dir in [gameDir, payload, backups] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        // Fake payload: content stands in for the pinned DLLs; the installer
        // records hashes it actually placed, so tests stay hermetic.
        for name in OptiScaler.current.files.keys {
            try Data("payload-\(name)".utf8).write(to: payload.appending(path: name))
        }
        return (root, gameDir, payload, backups)
    }

    private func remove(_ root: URL) { try? FileManager.default.removeItem(at: root) }

    private func peFixture(machine: UInt16) -> Data {
        var data = Data(count: 0x100)
        data[0] = 0x4d; data[1] = 0x5a                       // MZ
        let peOff = 0x80
        data[0x3c] = UInt8(peOff); data[0x3d] = 0            // e_lfanew
        data[peOff] = 0x50; data[peOff + 1] = 0x45           // "PE"
        data[peOff + 4] = UInt8(machine & 0xff)
        data[peOff + 5] = UInt8(machine >> 8)
        return data
    }

    @Test("Empty game dir reads as missing; install places the payload and reads back installed")
    func installIntoEmptyDir() throws {
        let f = try makeFixture(); defer { remove(f.root) }
        #expect(OptiScalerInstaller.state(exeDir: f.gameDir, key: "1", backups: f.backups) == .missing)
        try OptiScalerInstaller.install(exeDir: f.gameDir, slot: .winmm, key: "1",
                                        payload: f.payload, backups: f.backups)
        #expect(FileManager.default.fileExists(
            atPath: f.gameDir.appending(path: "winmm.dll").path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(
            atPath: f.gameDir.appending(path: "amd_fidelityfx_upscaler_vk.dll").path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(
            atPath: f.gameDir.appending(path: "OptiScaler.ini").path(percentEncoded: false)))
        #expect(OptiScalerInstaller.state(exeDir: f.gameDir, key: "1", backups: f.backups)
            == .installed(slot: .winmm))
    }

    @Test("An incumbent proxy is conflict, backed up on install, and restored byte-identical on remove")
    func conflictBackupRestore() throws {
        let f = try makeFixture(); defer { remove(f.root) }
        let incumbent = Data("reshade-or-dxmt-dll".utf8)
        try incumbent.write(to: f.gameDir.appending(path: "dxgi.dll"))
        #expect(OptiScalerInstaller.state(exeDir: f.gameDir, key: "2", backups: f.backups)
            == .conflict(slot: .dxgi))
        try OptiScalerInstaller.install(exeDir: f.gameDir, slot: .dxgi, key: "2",
                                        payload: f.payload, backups: f.backups)
        #expect(try Data(contentsOf: f.gameDir.appending(path: "dxgi.dll")) != incumbent)
        let outcome = try OptiScalerInstaller.remove(exeDir: f.gameDir, key: "2", backups: f.backups)
        #expect(outcome == .restoredBackup)
        #expect(try Data(contentsOf: f.gameDir.appending(path: "dxgi.dll")) == incumbent)
        #expect(OptiScalerInstaller.state(exeDir: f.gameDir, key: "2", backups: f.backups)
            == .conflict(slot: .dxgi))
    }

    @Test("Remove refuses to clobber a slot file modified after install")
    func removeRefusesModified() throws {
        let f = try makeFixture(); defer { remove(f.root) }
        try OptiScalerInstaller.install(exeDir: f.gameDir, slot: .winmm, key: "3",
                                        payload: f.payload, backups: f.backups)
        try Data("game-updated-this".utf8).write(to: f.gameDir.appending(path: "winmm.dll"))
        let outcome = try OptiScalerInstaller.remove(exeDir: f.gameDir, key: "3", backups: f.backups)
        #expect(outcome == .refusedModified)
        #expect(try Data(contentsOf: f.gameDir.appending(path: "winmm.dll")) == Data("game-updated-this".utf8))
    }

    @Test("Remove with nothing installed is a no-op outcome")
    func removeWhenMissing() throws {
        let f = try makeFixture(); defer { remove(f.root) }
        #expect(try OptiScalerInstaller.remove(exeDir: f.gameDir, key: "4", backups: f.backups) == .notInstalled)
    }

    @Test("PE machine parsing gates 32-bit exes out")
    func peMachineGate() throws {
        let f = try makeFixture(); defer { remove(f.root) }
        let exe64 = f.gameDir.appending(path: "game64.exe")
        let exe32 = f.gameDir.appending(path: "game32.exe")
        try peFixture(machine: 0x8664).write(to: exe64)
        try peFixture(machine: 0x014c).write(to: exe32)
        #expect(OptiScalerInstaller.peMachine(of: exe64) == 0x8664)
        #expect(OptiScalerInstaller.isSupportedExe(exe64))
        #expect(!OptiScalerInstaller.isSupportedExe(exe32))
        #expect(!OptiScalerInstaller.isSupportedExe(f.gameDir.appending(path: "absent.exe")))
    }

    @Test("Exe dir resolution prefers the Unreal Binaries/Win64 layout, else the game root")
    func exeDirResolution() throws {
        let f = try makeFixture(); defer { remove(f.root) }
        let fm = FileManager.default
        let win64 = f.gameDir.appending(path: "MyGame/Binaries/Win64")
        try fm.createDirectory(at: win64, withIntermediateDirectories: true)
        try peFixture(machine: 0x8664).write(to: win64.appending(path: "MyGame-Win64-Shipping.exe"))
        try peFixture(machine: 0x8664).write(to: f.gameDir.appending(path: "launcher.exe"))
        #expect(OptiScalerInstaller.exeDir(gameDir: f.gameDir).resolvingSymlinksInPath()
            == win64.resolvingSymlinksInPath())
        let flat = f.root.appending(path: "flat")
        try fm.createDirectory(at: flat, withIntermediateDirectories: true)
        try peFixture(machine: 0x8664).write(to: flat.appending(path: "flat.exe"))
        #expect(OptiScalerInstaller.exeDir(gameDir: flat) == flat)
    }

    @Test("Generated ini keeps frame generation off and log level auto")
    func generatedINIContents() {
        let ini = OptiScalerInstaller.generatedINI()
        #expect(ini.contains("[FrameGen]"))
        #expect(ini.contains("Enabled=false"))
        #expect(ini.contains("FGInput=nofg"))
        #expect(ini.contains("FGOutput=nofg"))
        #expect(ini.contains("[Upscalers]"))
        #expect(ini.contains("ShortcutKey=0x24"))
        #expect(ini.contains("Dx12Upscaler=auto"))
        #expect(!ini.contains("Enabled=true"))
    }
}
