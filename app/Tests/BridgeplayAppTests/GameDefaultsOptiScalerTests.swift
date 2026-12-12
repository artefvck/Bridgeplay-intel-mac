import Foundation
import Testing

@testable import BridgeplayApp

@Suite("OptiScaler game-defaults plumbing")
struct GameDefaultsOptiScalerTests {

    @Test("Choosing the optiscaler engine writes FRAMEGEN_ENGINE=optiscaler")
    func writesEngineChoice() {
        let on = GameDefaults.setting(.frameGenEngine, to: "optiscaler", in: "")
        #expect(on.contains("FRAMEGEN_ENGINE=optiscaler"))
    }

    @Test("Switching back to a built-in engine replaces the optiscaler choice")
    func replacesEngineChoice() {
        let text = GameDefaults.setting(.frameGenEngine, to: "optiscaler", in: "")
        let switched = GameDefaults.setting(.frameGenEngine, to: "metalfx", in: text)
        #expect(switched.contains("FRAMEGEN_ENGINE=metalfx"))
        #expect(!switched.contains("optiscaler"))
    }
}
