import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import Yams

private struct Configuration: Codable {
    var version = 1
    var pointerSensitivity: Double
    var pointerBoostMultiplier: Double
    var scrollSpeed: Double
    var deadzone: Double
    var virtualKeyboardEnabled: Bool
    var autoShowKeyboard: Bool
    var showDebugInfo: Bool
    var buttonMappings: [String: String]
    var stickMappings: [String: String]
}

@MainActor
final class ConfigurationManager: ObservableObject {
    @Published var errorMessage: String?
    private let inputEngine: InputEngine
    private let keyboardManager: GlobalKeyboardManager
    private let pathKey = "configurationFilePath"

    init(inputEngine: InputEngine, keyboardManager: GlobalKeyboardManager) {
        self.inputEngine = inputEngine
        self.keyboardManager = keyboardManager
    }

    func loadSaved() {
        guard let path = UserDefaults.standard.string(forKey: pathKey) else { return }
        load(from: URL(fileURLWithPath: path))
    }

    func chooseAndLoad() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "yaml") ?? .plainText, UTType(filenameExtension: "yml") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(from: url)
    }

    func chooseAndSave() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "yaml") ?? .plainText]
        panel.nameFieldStringValue = "GamepadMouse.yaml"
        if let path = UserDefaults.standard.string(forKey: pathKey) {
            let url = URL(fileURLWithPath: path)
            panel.directoryURL = url.deletingLastPathComponent()
            panel.nameFieldStringValue = url.lastPathComponent
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        save(to: url)
    }

    func save(to url: URL) {
        do {
            let configuration = Configuration(
                pointerSensitivity: inputEngine.pointerSensitivity,
                pointerBoostMultiplier: inputEngine.pointerBoostMultiplier,
                scrollSpeed: inputEngine.scrollSpeed,
                deadzone: inputEngine.deadzone,
                virtualKeyboardEnabled: keyboardManager.isEnabled,
                autoShowKeyboard: keyboardManager.autoShowOnTextFocus,
                showDebugInfo: UserDefaults.standard.bool(forKey: "showDebugInfo"),
                buttonMappings: Dictionary(uniqueKeysWithValues: inputEngine.buttonMappings.map { ($0.key.rawValue, $0.value.rawValue) }),
                stickMappings: Dictionary(uniqueKeysWithValues: inputEngine.stickMappings.map { ($0.key.rawValue, $0.value.rawValue) })
            )
            let yaml = try YAMLEncoder().encode(configuration)
            try yaml.write(to: url, atomically: true, encoding: .utf8)
            UserDefaults.standard.set(url.path, forKey: pathKey)
        } catch {
            errorMessage = "Could not save configuration: \(error.localizedDescription)"
        }
    }

    func load(from url: URL) {
        do {
            let yaml = try String(contentsOf: url, encoding: .utf8)
            let configuration = try YAMLDecoder().decode(Configuration.self, from: yaml)
            guard configuration.version == 1,
                  (200...4000).contains(configuration.pointerSensitivity),
                  configuration.pointerBoostMultiplier.isFinite, configuration.pointerBoostMultiplier > 0,
                  (5...120).contains(configuration.scrollSpeed),
                  (0.05...0.35).contains(configuration.deadzone),
                  configuration.buttonMappings.count == ControllerButton.allCases.count,
                  configuration.stickMappings.count == ControllerStick.allCases.count,
                  ControllerButton.allCases.allSatisfy({ configuration.buttonMappings[$0.rawValue].flatMap(ControllerAction.init(rawValue:)) != nil }),
                  ControllerStick.allCases.allSatisfy({ configuration.stickMappings[$0.rawValue].flatMap(StickAction.init(rawValue:)) != nil }) else {
                throw NSError(domain: "GamepadMouse.Configuration", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported or invalid configuration."])
            }
            inputEngine.pointerSensitivity = configuration.pointerSensitivity
            inputEngine.setPointerBoostMultiplier(configuration.pointerBoostMultiplier)
            inputEngine.scrollSpeed = configuration.scrollSpeed
            inputEngine.deadzone = configuration.deadzone
            for button in ControllerButton.allCases {
                inputEngine.setAction(ControllerAction(rawValue: configuration.buttonMappings[button.rawValue]!)!, for: button)
            }
            for stick in ControllerStick.allCases {
                inputEngine.setAction(StickAction(rawValue: configuration.stickMappings[stick.rawValue]!)!, for: stick)
            }
            keyboardManager.autoShowOnTextFocus = configuration.autoShowKeyboard
            keyboardManager.isEnabled = configuration.virtualKeyboardEnabled
            UserDefaults.standard.set(configuration.showDebugInfo, forKey: "showDebugInfo")
            UserDefaults.standard.set(url.path, forKey: pathKey)
        } catch {
            errorMessage = "Could not load configuration from \(url.path): \(error.localizedDescription)"
        }
    }
}
