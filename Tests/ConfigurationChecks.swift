import Foundation

@main
struct ConfigurationChecks {
    @MainActor
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("settings.yaml")
        let controller = ControllerService()
        let uiState = GamepadUIState()
        let keyboard = KeyboardInjector()
        let manager = GlobalKeyboardManager(controllerService: controller, gamepadUIState: uiState, keyboardInjector: keyboard)
        let engine = InputEngine(controllerService: controller, mouse: MouseInjector(), keyboard: keyboard, uiState: uiState)
        let configuration = ConfigurationManager(inputEngine: engine, keyboardManager: manager)

        precondition(!manager.isEnabled)
        manager.showPanel(autoTriggered: false)
        precondition(!manager.isPanelVisible && !uiState.onScreenKeyboardVisible)
        engine.pointerSensitivity = 2400
        engine.setPointerBoostMultiplier(3)
        engine.scrollSpeed = 70
        engine.deadzone = 0.2
        engine.setAction(.arrowLeft, for: .a)
        engine.setAction(.scroll, for: .left)
        manager.isEnabled = true
        manager.autoShowOnTextFocus = false
        configuration.save(to: url)
        precondition(configuration.errorMessage == nil)

        engine.pointerSensitivity = 1200
        engine.setPointerBoostMultiplier(2)
        engine.scrollSpeed = 35
        engine.deadzone = 0.12
        engine.setAction(.leftClick, for: .a)
        engine.setAction(.pointer, for: .left)
        manager.isEnabled = false
        manager.autoShowOnTextFocus = true
        let restoredManager = GlobalKeyboardManager(controllerService: controller, gamepadUIState: uiState, keyboardInjector: keyboard)
        let restoredEngine = InputEngine(controllerService: controller, mouse: MouseInjector(), keyboard: keyboard, uiState: uiState)
        let restoredConfiguration = ConfigurationManager(inputEngine: restoredEngine, keyboardManager: restoredManager)
        restoredConfiguration.loadSaved()
        precondition(restoredConfiguration.errorMessage == nil)
        precondition(restoredEngine.pointerSensitivity == 2400 && restoredEngine.pointerBoostMultiplier == 3)
        precondition(restoredEngine.scrollSpeed == 70 && restoredEngine.deadzone == 0.2)
        precondition(restoredEngine.buttonMappings[.a] == .arrowLeft && restoredEngine.stickMappings[.left] == .scroll)
        precondition(restoredManager.isEnabled && !restoredManager.autoShowOnTextFocus)

        let yaml = try String(contentsOf: url, encoding: .utf8)
        let invalidYAML = yaml.replacingOccurrences(of: "Arrow left", with: "Invalid action")
        precondition(invalidYAML != yaml)
        try invalidYAML.write(to: url, atomically: true, encoding: .utf8)
        restoredConfiguration.load(from: url)
        precondition(restoredConfiguration.errorMessage != nil && restoredEngine.pointerSensitivity == 2400)
        precondition(restoredEngine.buttonMappings[.a] == .arrowLeft && restoredManager.isEnabled)
        restoredManager.isEnabled = false
        print("Configuration checks passed")
    }
}
