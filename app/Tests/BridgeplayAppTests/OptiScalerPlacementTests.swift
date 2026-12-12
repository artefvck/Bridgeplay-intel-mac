import Foundation
import Testing

@testable import BridgeplayApp

@Suite("OptiScaler placement (per-game install + conf)")
struct OptiScalerPlacementTests {

    private struct Fixture {
        var root: URL
        var gameDir: URL
        var payload: URL
        var backups: URL
        var conf: URL
        var shipped: URL
    }

    private func makeFixture() throws -> Fixture {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "bridgeplay-opti-place-\(UUID().uuidString)")
        let gameDir = root.appending(path: "game")
        let payload = root.appending(path: "payload")
        let backups = root.appending(path: "backups")
        for dir in [gameDir, payload, backups] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        for name in OptiScaler.current.files.keys {
            try Data("payload-\(name)".utf8).write(to: payload.appending(path: name))
        }
        let shipped = root.appending(path: "default.conf")
        try Data().write(to: shipped)
        return Fixture(root: root, gameDir: gameDir, payload: payload, backups: backups,
                       conf: root.appending(path: "3132990.conf"), shipped: shipped)
    }

    private func peFixture(machine: UInt16, size: Int) -> Data {
        var data = Data(repeating: 0, count: max(size, 0x100))
        data[0] = 0x4d; data[1] = 0x5a
        data[0x3c] = 0x80
        data[0x80] = 0x50; data[0x81] = 0x45
        data[0x84] = UInt8(machine & 0xff)
        data[0x85] = UInt8(machine >> 8)
        return data
    }

    private func enable(_ f: Fixture, staged: Bool = true) throws {
        try OptiScalerPlacement.enable(
            appID: "3132990", gameDir: f.gameDir, payload: f.payload,
            payloadStaged: staged, backups: f.backups, confFile: f.conf, shippedFile: f.shipped)
    }

    @Test("Primary exe is the largest x86-64 exe in the folder")
    func primaryExePicksLargest64Bit() throws {
        let f = try makeFixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try peFixture(machine: 0x014c, size: 4096).write(to: f.gameDir.appending(path: "helper32.exe"))
        try peFixture(machine: 0x8664, size: 2048).write(to: f.gameDir.appending(path: "small64.exe"))
        let big = f.gameDir.appending(path: "game-Win64-Shipping.exe")
        try peFixture(machine: 0x8664, size: 8192).write(to: big)
        try Data("not a pe".utf8).write(to: f.gameDir.appending(path: "notes.exe"))
        #expect(OptiScalerPlacement.primaryExe(in: f.gameDir)?.resolvingSymlinksInPath()
            == big.resolvingSymlinksInPath())
    }

    @Test("Enable installs the proxy and writes both conf keys; disable removes and pins engine own")
    func enableDisableRoundTrip() throws {
        let f = try makeFixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try peFixture(machine: 0x8664, size: 4096).write(to: f.gameDir.appending(path: "game.exe"))
        try enable(f)
        #expect(FileManager.default.fileExists(
            atPath: f.gameDir.appending(path: "winmm.dll").path(percentEncoded: false)))
        let conf = try String(contentsOf: f.conf, encoding: .utf8)
        #expect(conf.contains("FRAMEGEN_ENGINE=optiscaler"))
        #expect(conf.contains("DLLOVERRIDES=winmm=n,b"))
        let outcome = try OptiScalerPlacement.disable(
            appID: "3132990", gameDir: f.gameDir, payload: f.payload,
            backups: f.backups, confFile: f.conf, shippedFile: f.shipped)
        #expect(outcome == .removed)
        #expect(!FileManager.default.fileExists(
            atPath: f.gameDir.appending(path: "winmm.dll").path(percentEncoded: false)))
        let after = try String(contentsOf: f.conf, encoding: .utf8)
        // Pinned, not reset: a global optiscaler default must not re-stage on relaunch.
        #expect(after.contains("FRAMEGEN_ENGINE=own"))
        #expect(!after.contains("DLLOVERRIDES"))
    }

    @Test("Enable refuses when the payload is not staged or no x86-64 exe exists")
    func enableRefusals() throws {
        let f = try makeFixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try peFixture(machine: 0x8664, size: 4096).write(to: f.gameDir.appending(path: "game.exe"))
        #expect(throws: (any Error).self) { try enable(f, staged: false) }
        let g = try makeFixture(); defer { try? FileManager.default.removeItem(at: g.root) }
        try peFixture(machine: 0x014c, size: 4096).write(to: g.gameDir.appending(path: "game32.exe"))
        #expect(throws: (any Error).self) { try enable(g) }
        #expect(!FileManager.default.fileExists(
            atPath: g.gameDir.appending(path: "winmm.dll").path(percentEncoded: false)))
    }

    @Test("Merged DLLOVERRIDES keeps other DLLs and replaces the slot's own entry")
    func mergedOverrides() {
        #expect(OptiScalerPlacement.mergedOverrides("", slot: .winmm) == "winmm=n,b")
        #expect(OptiScalerPlacement.mergedOverrides("dxgi=n,b", slot: .winmm) == "dxgi=n,b;winmm=n,b")
        #expect(OptiScalerPlacement.mergedOverrides("winmm=b", slot: .winmm) == "winmm=n,b")
        #expect(OptiScalerPlacement.removingSlot("winmm=n,b;dxgi=n", slot: .winmm) == "dxgi=n")
        #expect(OptiScalerPlacement.removingSlot("winmm=n,b", slot: .winmm) == "")
    }
}
