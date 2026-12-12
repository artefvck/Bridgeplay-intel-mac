import Foundation
import Testing

@testable import BridgeplayApp

@Suite("OptiScaler status and labels")
struct OptiScalerStatusTests {

    @Test("The optiscaler engine choice reads as OptiScaler, not the built-in engine")
    func engineLabel() {
        #expect(GameDefaultsView.optionLabel("optiscaler", for: .frameGenEngine) == "OptiScaler")
        #expect(GameDefaultsView.optionLabel("metalfx", for: .frameGenEngine) == "MetalFX")
        #expect(GameDefaultsView.optionLabel("own", for: .frameGenEngine)
            == String(localized: "Built-in optical flow"))
    }
}
