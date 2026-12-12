import Foundation
import Testing

@testable import BridgeplayApp

@Suite("OptiScaler per-game settings (ini parse/rewrite)")
struct OptiScalerSettingsTests {

    @Test("Generated ini parses to its own values")
    func parsesGenerated() {
        let parsed = OptiScalerSettings.parse(OptiScalerInstaller.generatedINI(menuKey: .home))
        #expect(parsed.menuKey == .home)
        #expect(!parsed.frameGenEnabled)
    }

    @Test("Menu key rewrite keeps every other section and line")
    func menuKeyRewritePreserves() {
        let text = OptiScalerInstaller.generatedINI(menuKey: .home)
        var settings = OptiScalerSettings.parse(text)
        settings.menuKey = .insert
        let out = settings.applying(to: text)
        #expect(out.contains("ShortcutKey=0x2D"))
        #expect(!out.contains("0x24"))
        #expect(out.contains("Dx12Upscaler=auto"))
        #expect(out.contains("LogLevel=auto"))
        #expect(OptiScalerSettings.parse(out).menuKey == .insert)
    }

    @Test("Frame generation on drops the nofg inputs; off pins them back")
    func frameGenToggle() {
        let text = OptiScalerInstaller.generatedINI()
        var settings = OptiScalerSettings.parse(text)
        settings.frameGenEnabled = true
        let on = settings.applying(to: text)
        #expect(on.contains("Enabled=true"))
        #expect(!on.contains("FGInput"))
        #expect(!on.contains("FGOutput"))
        #expect(OptiScalerSettings.parse(on).frameGenEnabled)

        var offSettings = OptiScalerSettings.parse(on)
        offSettings.frameGenEnabled = false
        let off = offSettings.applying(to: on)
        #expect(off.contains("Enabled=false"))
        #expect(off.contains("FGInput=nofg"))
        #expect(off.contains("FGOutput=nofg"))
        #expect(!OptiScalerSettings.parse(off).frameGenEnabled)
    }

    @Test("Player ini edits outside the touched keys survive; sections are section-scoped")
    func preservesPlayerLines() {
        let text = """
        [Upscalers]
        Dx12Upscaler=fsr

        [Menu]
        ShortcutKey=0x7B ; F12

        [FrameGen]
        Enabled=false
        FGInput=nofg
        FGOutput=nofg
        CustomKey=keepme
        """
        let parsed = OptiScalerSettings.parse(text)
        #expect(parsed.menuKey == .f12)
        let out = OptiScalerSettings(menuKey: .end, frameGenEnabled: false).applying(to: text)
        #expect(out.contains("Dx12Upscaler=fsr"))
        #expect(out.contains("CustomKey=keepme"))
        #expect(out.contains("ShortcutKey=0x23"))
        #expect(OptiScalerSettings.parse(out).menuKey == .end)
    }

    @Test("Missing sections are created at the end; empty ini gets both")
    func missingSectionsCreated() {
        let out = OptiScalerSettings(menuKey: .pageDown, frameGenEnabled: true).applying(to: "")
        let parsed = OptiScalerSettings.parse(out)
        #expect(parsed.menuKey == .pageDown)
        #expect(parsed.frameGenEnabled)
        #expect(out.contains("[Menu]"))
        #expect(out.contains("[FrameGen]"))
    }

    @Test("Same-named key in another section is not touched")
    func sectionScoped() {
        let text = """
        [Other]
        ShortcutKey=0x2D

        [Menu]
        ShortcutKey=0x24
        """
        let out = OptiScalerSettings(menuKey: .insert, frameGenEnabled: false).applying(to: text)
        #expect(out.contains("[Other]\nShortcutKey=0x2D"))
        #expect(OptiScalerSettings.parse(out).menuKey == .insert)
    }
}
