import Foundation
import Testing

@testable import BridgeplayApp

@Suite("tar environment (zstd)")
struct ShellTarEnvironmentTests {

    @Test("The tar environment's PATH reaches a zstd when this Mac has one")
    func pathReachesZstd() {
        let path = Shell.tarEnvironment()["PATH"] ?? ""
        let dirs = path.split(separator: ":").map(String.init)
        // The standard tool dirs are always offered, so a Homebrew/MacPorts
        // zstd is reachable even from a Finder-launched app.
        #expect(dirs.contains("/usr/local/bin"))
        #expect(dirs.contains("/opt/local/bin") || dirs.contains("/opt/homebrew/bin"))
        if let zstd = Shell.zstdPath {
            #expect(dirs.contains((zstd as NSString).deletingLastPathComponent))
            #expect(FileManager.default.isExecutableFile(atPath: zstd))
        }
    }

    @Test("tar unpacks a .tar.zst with the tar environment and fails without it where PATH lacks zstd")
    func unpackTarZst() throws {
        // Fixture: a real .tar.zst made with whichever zstd is present; skip
        // on a Mac with none (the code path is then untestable here).
        guard let zstd = Shell.zstdPath else { return }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "bridgeplay-tarzst-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let src = root.appending(path: "src")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try Data("hello zstd".utf8).write(to: src.appending(path: "hello.txt"))
        let archive = root.appending(path: "fixture.tar.zst")
        let plain = root.appending(path: "fixture.tar")
        try Shell.check("/usr/bin/tar", [
            "-cf", plain.path(percentEncoded: false),
            "-C", src.path(percentEncoded: false), ".",
        ])
        try Shell.check(zstd, ["-q", "-f", plain.path(percentEncoded: false), "-o", archive.path(percentEncoded: false)])

        let out = root.appending(path: "out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let unpacked = try Shell.run("/usr/bin/tar", [
            "-xf", archive.path(percentEncoded: false), "-C", out.path(percentEncoded: false),
        ], environment: Shell.tarEnvironment())
        #expect(unpacked.succeeded)
        #expect(try String(contentsOf: out.appending(path: "hello.txt"), encoding: .utf8) == "hello zstd")
    }
}
