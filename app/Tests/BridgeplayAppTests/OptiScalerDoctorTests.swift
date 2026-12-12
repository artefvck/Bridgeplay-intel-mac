import Foundation
import Testing

@testable import BridgeplayApp

@Suite("OptiScaler doctor")
struct OptiScalerDoctorTests {

    private func fixture() throws -> (root: URL, gameDir: URL, payload: URL, backups: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "bridgeplay-opti-doc-\(UUID().uuidString)")
        let gameDir = root.appending(path: "game")
        let payload = root.appending(path: "payload")
        let backups = root.appending(path: "backups")
        for dir in [gameDir, payload, backups] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        for name in OptiScaler.current.files.keys {
            try Data("payload-\(name)".utf8).write(to: payload.appending(path: name))
        }
        return (root, gameDir, payload, backups)
    }

    @Test("Healthy install reports nothing; staged-payload problems still surface")
    func healthyIsQuiet() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try OptiScalerInstaller.install(exeDir: f.gameDir, slot: .winmm, key: "9",
                                        payload: f.payload, backups: f.backups)
        // Fixture payload content is not the pinned bytes, so the payload
        // itself reports problems; the game-side install reports none.
        let problems = OptiScalerInstaller.doctor(exeDir: f.gameDir, key: "9",
                                                  payload: f.payload, backups: f.backups)
        #expect(problems.allSatisfy { $0.contains("payload is incomplete") })
    }

    @Test("A missing support file next to the game is reported")
    func missingSupportFile() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try OptiScalerInstaller.install(exeDir: f.gameDir, slot: .winmm, key: "10",
                                        payload: f.payload, backups: f.backups)
        try FileManager.default.removeItem(at: f.gameDir.appending(path: "libxess.dll"))
        let problems = OptiScalerInstaller.doctor(exeDir: f.gameDir, key: "10",
                                                  payload: f.payload, backups: f.backups)
        #expect(problems.contains { $0.contains("libxess.dll is missing") })
    }

    @Test("An occupied slot reads as conflict in the doctor report")
    func conflictReported() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try Data("someone elses dll".utf8).write(to: f.gameDir.appending(path: "version.dll"))
        let problems = OptiScalerInstaller.doctor(exeDir: f.gameDir, key: "11",
                                                  payload: f.payload, backups: f.backups)
        #expect(problems.contains { $0.contains("version.dll already exists") })
    }
}
