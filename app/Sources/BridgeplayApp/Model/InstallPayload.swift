// Deploys core Bridgeplay components into the copy of CrossOver that Bridgeplay deploys to the Steam location

import Foundation

enum InstallPayload {
    static let step = String(localized: "Find Bridgeplay's components")

    struct Located: Sendable {
        let dylib: URL
        let overlayShim: URL
        let iconmaker: URL
        let appinfo: URL
        let run: URL
        let builtAt: Int64

        let signatures: [URL]
        let fontsRoot: URL
        let fonts: [String]
        // payload/gamefixes/*.conf, installed into SupportPaths.gamefixesDefault.
        var gamefixes: [URL] = []
    }

    static func root(in bundle: Bundle = .module) throws -> URL {
        guard let url = bundle.url(forResource: "payload", withExtension: nil) else {
            throw StepFailure(
                step: step,
                detail: String(localized: "This build of Bridgeplay carries no components at all.")
            )
        }
        return url
    }

    static func locate(in bundle: Bundle = .module) throws -> Located {
        try locate(root: try root(in: bundle))
    }

    static func locateGamefixes(in root: URL) throws -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: root.appending(path: "gamefixes"), includingPropertiesForKeys: nil
        )) ?? []).filter { ["conf", "seed"].contains($0.pathExtension) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func locate(root: URL) throws -> Located {
        let files = FileManager.default

        let dylib = root.appending(path: SupportPaths.dylibName)
        let shim = root.appending(path: "overlay-shim.dylib")
        let iconmaker = root.appending(path: "iconmaker")
        let appinfo = root.appending(path: "appinfo")
        let run = root.appending(path: "run")
        let stamp = try? String(contentsOf: root.appending(path: "build-time"), encoding: .utf8)
        let builtAt = stamp.flatMap { Int64($0.trimmingCharacters(in: .whitespacesAndNewlines)) }

        var missing: [String] = []
        if !files.fileExists(atPath: dylib.path(percentEncoded: false)) {
            missing.append(SupportPaths.dylibName)
        }
        if !files.fileExists(atPath: shim.path(percentEncoded: false)) {
            missing.append("overlay-shim.dylib")
        }
        if !files.fileExists(atPath: iconmaker.path(percentEncoded: false)) {
            missing.append("iconmaker")
        }
        if !files.fileExists(atPath: appinfo.path(percentEncoded: false)) {
            missing.append("appinfo")
        }
        if !files.fileExists(atPath: run.path(percentEncoded: false)) { missing.append("run") }
        if (builtAt ?? 0) <= 0 { missing.append("build-time") }

        // The host arch's database when the payload carries one. On Intel no x86_64
        // database ships yet, so the list stays empty: install proceeds and the dylib
        // leaves its steamclient hooks off rather than guessing an address.
        let arm64Dir = root.appending(path: "signatures/macos.arm64")
        let hostDir = root.appending(path: "signatures/\(SupportPaths.signatureArch)")
        func jsons(in dir: URL) -> [URL] {
            ((try? files.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil
            )) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        var signatures = jsons(in: hostDir)
        if signatures.isEmpty && SetupChecks.isAppleSilicon {
            signatures = jsons(in: arm64Dir)
            missing.append("signatures/macos.arm64/*.json")
        }

        let fontsRoot = root.appending(path: "fonts")
        let fonts = (files.subpaths(atPath: fontsRoot.path(percentEncoded: false)) ?? [])
            .filter { $0.hasSuffix(".ttf") || $0.hasSuffix(".ttc") }.sorted()
        if fonts.isEmpty { missing.append("fonts") }

        guard missing.isEmpty, let builtAt, builtAt > 0 else {
            throw StepFailure(
                step: step,
                detail: String(localized: "These components are missing: \(missing.joined(separator: ", ")). Run make app-payload and build the app again.")
            )
        }

        let gamefixes = try locateGamefixes(in: root)

        return Located(
            dylib: dylib, overlayShim: shim, iconmaker: iconmaker,
            appinfo: appinfo, run: run, builtAt: builtAt, signatures: signatures,
            fontsRoot: fontsRoot, fonts: fonts,
            gamefixes: gamefixes
        )
    }
}
