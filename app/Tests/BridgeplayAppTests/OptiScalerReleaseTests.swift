import Foundation
import Testing

@testable import BridgeplayApp

@Suite("OptiScaler pinned release")
struct OptiScalerReleaseTests {

    @Test("The pinned archive is the exact upstream v0.9.5 release proven in the spike")
    func pinnedArchive() {
        #expect(OptiScaler.current.archive == "Optiscaler_0.9.5-final.20261116.7z")
        #expect(OptiScaler.current.sha256
            == "77e3ed76bed04e1fb32bacb5a72799ff172f3da22ed5231c0cf3e84fe6761662")
        #expect(OptiScaler.current.bases.contains(
            URL(string: "https://github.com/optiscaler/OptiScaler/releases/download/v0.9.5")!))
    }

    @Test("The manifest stages the upscaler set only: no fakenvapi, setup scripts, frame-gen or AMDNR")
    func manifestContents() {
        let files = OptiScaler.current.files
        #expect(files.keys.contains("OptiScaler.dll"))
        #expect(files.keys.contains("amd_fidelityfx_upscaler_dx12.dll"))
        #expect(files.keys.contains("amd_fidelityfx_upscaler_vk.dll"))
        #expect(files.keys.contains("libxess.dll"))
        #expect(files.keys.contains("OptiScaler.ini"))
        for path in files.keys {
            #expect(!path.contains("fakenvapi"), "\(path)")
            #expect(!path.hasPrefix("setup_"), "\(path)")
            #expect(!path.contains("framegeneration"), "\(path)")
            #expect(!path.contains("dlssg_to_fsr3"), "\(path)")
        }
        for (path, hash) in files {
            #expect(hash.count == 64, "\(path)")
            #expect(hash.allSatisfy { $0.isHexDigit }, "\(path)")
        }
    }

    @Test("An empty payload dir reports every manifest file as a problem; garbage files too")
    func problemsInEmptyDir() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "bridgeplay-optiscaler-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #expect(Set(OptiScaler.problems(in: root)) == Set(OptiScaler.current.files.keys))
        for path in OptiScaler.current.files.keys {
            try Data("not the pinned dll".utf8).write(to: root.appending(path: path))
        }
        #expect(Set(OptiScaler.problems(in: root))
            == Set(OptiScaler.current.files.keys).subtracting([OptiScalerInstaller.iniFile]))
    }
}
