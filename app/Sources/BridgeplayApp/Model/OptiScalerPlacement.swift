// Per-game OptiScaler placement: installs/removes the proxy DLL next to the
// game's real exe (OptiScalerInstaller) and writes the matching per-game
// conf keys (FRAMEGEN_ENGINE=optiscaler, DLLOVERRIDES=<slot>=n,b) through
// GameDefaults, so the run script picks both up for that app only.

import Foundation

enum OptiScalerPlacement {

    // The game's own exe: the largest x86-64 PE in the folder. Helpers and
    // crash handlers are smaller; 32-bit exes are skipped outright.
    static func primaryExe(in exeDir: URL) -> URL? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: exeDir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return nil }
        let candidates = entries.filter {
            $0.pathExtension.lowercased() == "exe" && OptiScalerInstaller.isSupportedExe($0)
        }
        return candidates.max { lhs, rhs in
            let lSize = (try? lhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let rSize = (try? rhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if lSize != rSize { return lSize < rSize }
            return lhs.lastPathComponent > rhs.lastPathComponent
        }
    }

    static func mergedOverrides(_ existing: String, slot: OptiScalerSlot) -> String {
        let kept = removingSlot(existing, slot: slot)
        return kept.isEmpty ? "\(slot.rawValue)=n,b" : "\(kept);\(slot.rawValue)=n,b"
    }

    static func removingSlot(_ existing: String, slot: OptiScalerSlot) -> String {
        existing.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { entry in
                guard let name = entry.split(separator: "=", maxSplits: 1).first else { return true }
                return name.trimmingCharacters(in: .whitespaces).lowercased() != slot.rawValue
            }
            .joined(separator: ";")
    }

    static func enable(
        appID: String, gameDir: URL, payload: URL, payloadStaged: Bool,
        slot: OptiScalerSlot = .winmm, backups: URL, confFile: URL, shippedFile: URL
    ) throws {
        guard payloadStaged else {
            throw StepFailure(
                step: OptiScaler.step,
                detail: "OptiScaler is not staged yet; download it from the Status page first.")
        }
        let exeDir = OptiScalerInstaller.exeDir(gameDir: gameDir)
        guard primaryExe(in: exeDir) != nil else {
            throw StepFailure(
                step: OptiScaler.step,
                detail: "No 64-bit game executable found in \(exeDir.path(percentEncoded: false)); OptiScaler cannot be installed for this game.")
        }
        try OptiScalerInstaller.install(exeDir: exeDir, slot: slot, key: appID,
                                        payload: payload, backups: backups)
        let current = GameDefaults.read(confFile)
        let merged = mergedOverrides(GameDefaults.value(.dllOverrides, in: current) ?? "", slot: slot)
        try GameDefaults.set(.frameGenEngine, to: "optiscaler", at: confFile, shipped: shippedFile)
        try GameDefaults.set(.dllOverrides, to: merged, at: confFile, shipped: shippedFile)
    }

    // Removes the proxy (restoring any backed-up incumbent) and pins the
    // per-game engine to own. Resetting to nil would not stick: the Game
    // Defaults dropdown writes the global conf, so a global optiscaler
    // default would re-stage OptiScaler on the next launch. A refused
    // removal (slot file changed since install) leaves the conf untouched:
    // OptiScaler is still there.
    static func disable(
        appID: String, gameDir: URL, payload: URL,
        backups: URL, confFile: URL, shippedFile: URL
    ) throws -> OptiScalerRemoveOutcome {
        let exeDir = OptiScalerInstaller.exeDir(gameDir: gameDir)
        let slot: OptiScalerSlot
        switch OptiScalerInstaller.state(exeDir: exeDir, key: appID, backups: backups) {
        case .installed(let installedSlot): slot = installedSlot
        default: slot = .winmm
        }
        let outcome = try OptiScalerInstaller.remove(exeDir: exeDir, key: appID, backups: backups)
        if outcome != .refusedModified {
            try GameDefaults.set(.frameGenEngine, to: "own", at: confFile, shipped: shippedFile,
                                 alwaysWrite: true)
            let current = GameDefaults.read(confFile)
            let remaining = removingSlot(GameDefaults.value(.dllOverrides, in: current) ?? "", slot: slot)
            try GameDefaults.set(.dllOverrides, to: remaining.isEmpty ? nil : remaining,
                                 at: confFile, shipped: shippedFile)
        }
        return outcome
    }

    // Production entries: resolve the game's Steam folder and per-game conf
    // from its prefix. Payload staging is the caller's (Status page) job, so
    // an unstaged payload fails loudly instead of downloading mid-toggle.
    static func enable(appID: String, prefix: WinePrefix, slot: OptiScalerSlot = .winmm) throws {
        try enable(
            appID: appID, gameDir: gameDir(for: prefix), payload: OptiScaler.payloadDir(),
            payloadStaged: OptiScaler.isStaged(), slot: slot,
            backups: SupportPaths.backups, confFile: confFile(for: appID),
            shippedFile: shippedDefaults)
    }

    static func disable(appID: String, prefix: WinePrefix) throws -> OptiScalerRemoveOutcome {
        try disable(
            appID: appID, gameDir: gameDir(for: prefix), payload: OptiScaler.payloadDir(),
            backups: SupportPaths.backups, confFile: confFile(for: appID),
            shippedFile: shippedDefaults)
    }

    static func isInstalled(appID: String, prefix: WinePrefix) -> Bool {
        guard let dir = try? gameDir(for: prefix) else { return false }
        let state = OptiScalerInstaller.state(
            exeDir: OptiScalerInstaller.exeDir(gameDir: dir), key: appID, backups: SupportPaths.backups)
        if case .installed = state { return true }
        return false
    }

    static func iniFile(appID: String, prefix: WinePrefix) throws -> URL {
        try OptiScalerInstaller.exeDir(gameDir: gameDir(for: prefix))
            .appending(path: OptiScalerInstaller.iniFile)
    }

    private static func gameDir(for prefix: WinePrefix) throws -> URL {
        guard let dir = PrefixStore.installDirectory(of: prefix) else {
            throw StepFailure(
                step: OptiScaler.step,
                detail: "This game is not installed in any Steam library; OptiScaler cannot be placed for it.")
        }
        return dir
    }

    private static func confFile(for appID: String) -> URL {
        SupportPaths.gamefixes.appending(path: "\(appID).conf")
    }

    private static var shippedDefaults: URL {
        SupportPaths.gamefixesDefault.appending(path: "default.conf")
    }
}
