// Upstream OptiScaler, staged pinned so a per-game install never downloads at
// launch time. Deliberately upstream-only (GPL-3.0): AMDNR's FSR4/neural extras
// need RDNA ML hardware + Adrenalin and cannot run through MoltenVK/DXMT/D3DMetal
// on macOS. Frame-generation DLLs are excluded on purpose: FG stays off (see
// OptiScalerInstaller), and the present-path hooks are unproven under Metal
// translation. The archive is .7z; /usr/bin/tar (bsdtar/libarchive) reads it.

import Foundation

enum OptiScaler {

    static let step = "Download OptiScaler"

    // The exact release proven in the 2026-12-12 spike: loaded as a winmm.dll
    // proxy under the WineHQ free engine, ini picked up from the game folder.
    static let current = BackendRelease(
        name: "OptiScaler 0.9.5",
        archive: "Optiscaler_0.9.5-final.20261116.7z",
        sha256: "77e3ed76bed04e1fb32bacb5a72799ff172f3da22ed5231c0cf3e84fe6761662",
        bases: [URL(string: "https://github.com/optiscaler/OptiScaler/releases/download/v0.9.5")!],
        // The archive lays its files flat at the root.
        tree: "",
        files: [
            "OptiScaler.dll": "e2300905b2b7e6e14c8c4b02c0c555c4582fafc92a2e36e117ce027b7e259d59",
            "OptiScaler.ini": "4f3314dc1fc4ecad800b2ce99c2adf972eda3954504dc3a273487ddaab75924d",
            "amd_fidelityfx_dx12.dll": "e2191d3c0828be45eb8affd4e3ec0378f2293adc345b772a7170edcf3b021ecb",
            "amd_fidelityfx_vk.dll": "38a56a01fb3565c0757d9f5c1e4e69de4b65e5f2e5769b323b200dc1f142bab9",
            "amd_fidelityfx_upscaler_dx12.dll":
                "aad4fccccb29084a655f9a4f9f613bd22c8c03fb4a0f8840148cc6543b4ccace",
            "amd_fidelityfx_upscaler_vk.dll": "4a7e895af6e0b615d40a84d59eb8c2b1054ad91cdd0c739567940270d51bdab7",
            "libxess.dll": "251659dd84a3e84de67c886a4186e01f3eca49b00641906fe38bb6b807e5d5b7",
            "libxess_dx11.dll": "c7cfe86f0c9d94e4fb3696d3cd5035e2bbb6a8b1b0572f8b7395a4cdfd0c625e",
        ]
    )

    static var downloads: URL { FreeEngine.downloads }

    static func payloadDir(in support: URL = SupportPaths.support) -> URL {
        support.appending(path: "optiscaler", directoryHint: .isDirectory)
    }

    // Manifest files absent from `dir` or differing from their pinned hash.
    // The ini is the exception: staging replaces the upstream template with
    // our generated one (OptiScalerInstaller.generatedINI), so only its
    // presence is checked.
    static func problems(in dir: URL, release: BackendRelease = current) -> [String] {
        release.files.filter { path, hash in
            let file = dir.appending(path: path)
            if path == OptiScalerInstaller.iniFile {
                return !FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
            }
            return Digest.sha256IfPresent(file) != hash
        }.keys.sorted()
    }

    static func isStaged(in dir: URL? = nil, release: BackendRelease = current) -> Bool {
        problems(in: dir ?? payloadDir(), release: release).isEmpty
    }

    // Rewrites the staged payload's ini with the current menu-key preference
    // (already-placed per-game inis are the player's and stay untouched).
    static func rewriteStagedINI(in dir: URL? = nil) {
        let dir = dir ?? payloadDir()
        let ini = dir.appending(path: OptiScalerInstaller.iniFile)
        guard FileManager.default.fileExists(atPath: ini.path(percentEncoded: false)) else { return }
        try? OptiScalerInstaller.generatedINI()
            .write(to: ini, atomically: true, encoding: .utf8)
    }

    // Downloads (or reuses) the pinned archive and stages the manifest files
    // flat into the payload dir. Already-staged payloads return without work.
    static func installPayload(
        into payload: URL? = nil,
        downloads: URL = OptiScaler.downloads,
        release: BackendRelease = current,
        report: @escaping @Sendable (PinnedDownload.Progress) -> Void = { _ in }
    ) async throws -> URL {
        let payload = payload ?? payloadDir()
        if isStaged(in: payload, release: release) { return payload }
        let archive = try await PinnedDownload.obtain(
            file: release.archive, sha256: release.sha256, bases: release.bases,
            into: downloads, step: step, from: "GitHub", report: report
        )
        try unpack(archive, into: payload, release: release)
        return payload
    }

    // Unpacks the archive into a staging dir, verifies every manifest file
    // against its pin, then places them flat in the payload dir. Nothing is
    // placed unless the whole manifest verifies.
    static func unpack(_ archive: URL, into payload: URL, release: BackendRelease = current) throws {
        let fm = FileManager.default
        let staging = payload.appending(path: ".\(payload.lastPathComponent).new", directoryHint: .isDirectory)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let result = try Shell.run("/usr/bin/tar", [
            "-xf", archive.path(percentEncoded: false), "-C", staging.path(percentEncoded: false),
        ], environment: Shell.tarEnvironment())
        guard result.status == 0 else {
            throw StepFailure(
                step: step,
                detail: "Unpacking \(archive.lastPathComponent) failed. "
                    + result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        for (path, hash) in release.files.sorted(by: { $0.key < $1.key }) {
            let source = staging.appending(path: path)
            guard Digest.sha256IfPresent(source) == hash else {
                throw StepFailure(step: step, detail: "\(release.archive) has no pinned \(path).")
            }
        }

        try fm.createDirectory(at: payload, withIntermediateDirectories: true)
        for (path, _) in release.files {
            let source = staging.appending(path: path)
            let destination = payload.appending(path: path)
            try? fm.removeItem(at: destination)
            try fm.copyItem(at: source, to: destination)
        }
        // The staged ini is ours (tuned defaults), not the upstream template.
        try OptiScalerInstaller.generatedINI()
            .write(to: payload.appending(path: OptiScalerInstaller.iniFile), atomically: true, encoding: .utf8)
    }
}
