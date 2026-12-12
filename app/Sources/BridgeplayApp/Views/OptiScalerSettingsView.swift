// Per-game OptiScaler settings sheet (Prefixes > game > OptiScaler >
// Settings…). Edits that game's OptiScaler.ini only; the global menu-key
// preference on the Status page still governs newly enabled games.

import SwiftUI

struct OptiScalerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings: OptiScalerSettings
    var gameTitle: String
    var onApply: (OptiScalerSettings) -> Void

    init(settings: OptiScalerSettings, gameTitle: String,
         onApply: @escaping (OptiScalerSettings) -> Void) {
        _settings = State(initialValue: settings)
        self.gameTitle = gameTitle
        self.onApply = onApply
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("OptiScaler — \(gameTitle)")
                .font(.headline)
            Picker("Menu key", selection: $settings.menuKey) {
                ForEach(OptiScalerMenuKey.allCases, id: \.self) { key in
                    Text(key.label).tag(key)
                }
            }
            Toggle("Frame generation", isOn: $settings.frameGenEnabled)
            if settings.frameGenEnabled {
                Text("Frame generation's present-path hooks are unproven under Metal translation (DXMT/D3DMetal). If the game breaks, turn this back off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("This game only. Takes effect the next time the game starts.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    onApply(settings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
