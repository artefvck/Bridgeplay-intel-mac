// Per-game OptiScaler settings: the two knobs Bridgeplay itself generates
// into a game's OptiScaler.ini (menu key, frame generation on/off), edited
// surgically so every other line the player put there survives untouched.
// Frame generation off is our generated state (Enabled=false with the
// FG inputs pinned to nofg); on drops the FGInput/FGOutput lines, which is
// upstream's auto default.

import Foundation

struct OptiScalerSettings: Equatable, Sendable {
    var menuKey: OptiScalerMenuKey
    var frameGenEnabled: Bool

    static func parse(_ text: String) -> OptiScalerSettings {
        var settings = OptiScalerSettings(menuKey: .current(), frameGenEnabled: false)
        if let raw = value(in: text, section: "Menu", key: "ShortcutKey"),
           let code = Int(raw.replacingOccurrences(of: "0x", with: "").replacingOccurrences(of: "0X", with: ""),
                          radix: 16),
           let key = OptiScalerMenuKey(rawValue: code) {
            settings.menuKey = key
        }
        if let raw = value(in: text, section: "FrameGen", key: "Enabled") {
            settings.frameGenEnabled = raw.lowercased() == "true"
        }
        return settings
    }

    func applying(to text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while lines.last == "" { lines.removeLast() }
        lines = Self.setKey("ShortcutKey=\(menuKey.iniValue)", section: "Menu", key: "ShortcutKey", in: lines)
        lines = Self.setKey("Enabled=\(frameGenEnabled ? "true" : "false")",
                            section: "FrameGen", key: "Enabled", in: lines)
        if frameGenEnabled {
            lines = Self.removeKey(section: "FrameGen", key: "FGInput", in: lines)
            lines = Self.removeKey(section: "FrameGen", key: "FGOutput", in: lines)
        } else {
            lines = Self.setKey("FGInput=nofg", section: "FrameGen", key: "FGInput", in: lines)
            lines = Self.setKey("FGOutput=nofg", section: "FrameGen", key: "FGOutput", in: lines)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Section-aware line edits

    private static func sectionName(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") else { return nil }
        return String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
    }

    private static func assignment(_ line: String) -> (key: String, value: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix(";"), !trimmed.hasPrefix("["),
              let eq = trimmed.firstIndex(of: "=") else { return nil }
        var value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        if let comment = value.firstIndex(of: ";") {
            value = String(value[..<comment]).trimmingCharacters(in: .whitespaces)
        }
        return (String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces), value)
    }

    // The (start, end) line range of a section's body; end is the next header or EOF.
    private static func body(of section: String, in lines: [String]) -> (start: Int, end: Int)? {
        var start: Int?
        for (index, line) in lines.enumerated() {
            guard let name = sectionName(line) else { continue }
            if let start { return (start + 1, index) }
            if name.caseInsensitiveCompare(section) == .orderedSame { start = index }
        }
        return start.map { ($0 + 1, lines.count) }
    }

    private static func value(in text: String, section: String, key: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let body = body(of: section, in: lines) else { return nil }
        for line in lines[body.start..<body.end] {
            if let parsed = assignment(line), parsed.key.caseInsensitiveCompare(key) == .orderedSame {
                return parsed.value
            }
        }
        return nil
    }
    private static func setKey(_ newLine: String, section: String, key: String, in lines: [String]) -> [String] {
        var lines = lines
        if let body = body(of: section, in: lines) {
            for index in body.start..<body.end {
                if let parsed = assignment(lines[index]),
                   parsed.key.caseInsensitiveCompare(key) == .orderedSame {
                    lines[index] = newLine
                    return lines
                }
            }
            lines.insert(newLine, at: body.end)
            return lines
        }
        lines.append("[\(section)]")
        lines.append(newLine)
        return lines
    }

    private static func removeKey(section: String, key: String, in lines: [String]) -> [String] {
        guard let body = body(of: section, in: lines) else { return lines }
        return lines.enumerated().filter { index, line in
            guard body.start <= index && index < body.end else { return true }
            return assignment(line)?.key.caseInsensitiveCompare(key) != .orderedSame
        }.map(\.element)
    }
}
