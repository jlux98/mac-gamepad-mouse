import AppKit
import Combine
import Foundation
import GameController

enum ControllerAction: String, CaseIterable {
    case none = "None"
    case leftClick = "Left click"
    case rightClick = "Right click"
    case middleClick = "Middle click"
    case pointerBoost = "Pointer boost"
    case arrowUp = "Arrow up"
    case arrowDown = "Arrow down"
    case arrowLeft = "Arrow left"
    case arrowRight = "Arrow right"
    case toggleLeftStick = "Toggle left stick"
    case toggleRightStick = "Toggle right stick"
}

enum ControllerButton: String, CaseIterable {
    case a = "A", b = "B", x = "X", y = "Y"
    case leftStick = "L3 (left stick click)", rightStick = "R3 (right stick click)"
    case leftShoulder = "Left shoulder", rightShoulder = "Right shoulder"
    case leftTrigger = "Left trigger", rightTrigger = "Right trigger"
    case dpadUp = "D-pad up", dpadDown = "D-pad down", dpadLeft = "D-pad left", dpadRight = "D-pad right"

    var defaultAction: ControllerAction {
        switch self {
        case .a, .leftStick: return .leftClick
        case .b, .rightStick: return .rightClick
        case .x: return .middleClick
        case .y: return .pointerBoost
        case .dpadUp: return .arrowUp
        case .dpadDown: return .arrowDown
        case .dpadLeft: return .arrowLeft
        case .dpadRight: return .arrowRight
        default: return .none
        }
    }

    var reservedByKeyboard: Bool {
        switch self {
        case .a, .b, .x, .y, .leftShoulder, .rightShoulder, .dpadUp, .dpadDown, .dpadLeft, .dpadRight:
            return true
        default:
            return false
        }
    }
}

enum StickAction: String, CaseIterable {
    case none = "None", pointer = "Move pointer", scroll = "Scroll"
}

enum ControllerStick: String, CaseIterable {
    case left = "Left stick", right = "Right stick"
    var defaultAction: StickAction { self == .left ? .pointer : .scroll }
}

/// 60 Hz poll: maps extended gamepad → mouse injector (and D-pad arrows when the OSK is closed).
final class InputEngine: ObservableObject {

    /// When mouse control runs its main timer, keyboard manager folds focus polling into this loop (avoids a second 30 Hz timer on the main RunLoop).
    weak var mergePollCoordinator: GlobalKeyboardManager?

    @Published var isEnabled = false
    @Published var pointerSensitivity: Double = 1200
    @Published private(set) var pointerBoostMultiplier: Double = 2.0
    @Published var scrollSpeed: Double = 35
    @Published var deadzone: Double = 0.12
    @Published private(set) var buttonMappings: [ControllerButton: ControllerAction] = [:]
    @Published private(set) var stickMappings: [ControllerStick: StickAction] = [:]

    @Published private(set) var lastTickSummary: String = ""

    private let controllerService: ControllerService
    private let mouse: MouseInjector
    private let keyboard: KeyboardInjector
    private let uiState: GamepadUIState
    private var timer: Timer?

    private var leftDown = false
    private var rightDown = false
    private var otherDown = false
    private var lastTickTime: Date?

    private let dpadThreshold: Float = 0.45
    private var arrowRepeatDeadline: [ControllerAction: Date] = [:]
    private let dpadRepeatInitial: TimeInterval = 0.35
    private let dpadRepeatInterval: TimeInterval = 0.08

    private var mergedPollFrameIndex = 0

    /// Tracks which stick actions are currently toggled (swapped from their mapping).
    private var toggledSticks: Set<ControllerStick> = []

    init(controllerService: ControllerService, mouse: MouseInjector, keyboard: KeyboardInjector, uiState: GamepadUIState) {
        self.controllerService = controllerService
        self.mouse = mouse
        self.keyboard = keyboard
        self.uiState = uiState
        let savedButtons = UserDefaults.standard.dictionary(forKey: "buttonMappings") as? [String: String] ?? [:]
        let savedSticks = UserDefaults.standard.dictionary(forKey: "stickMappings") as? [String: String] ?? [:]
        for button in ControllerButton.allCases {
            buttonMappings[button] = savedButtons[button.rawValue].flatMap(ControllerAction.init(rawValue:)) ?? button.defaultAction
        }
        for stick in ControllerStick.allCases {
            stickMappings[stick] = savedSticks[stick.rawValue].flatMap(StickAction.init(rawValue:)) ?? stick.defaultAction
        }
    }

    func setAction(_ action: ControllerAction, for button: ControllerButton) {
        buttonMappings[button] = action
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: buttonMappings.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: "buttonMappings")
    }

    func setAction(_ action: StickAction, for stick: ControllerStick) {
        stickMappings[stick] = action
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: stickMappings.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: "stickMappings")
    }

    deinit {
        stopTimer()
        releaseAllButtons()
    }

    func updateAccessibilityTrustState() {
        if !AccessibilityGate.isTrusted {
            isEnabled = false
        }
    }

    func setPointerBoostMultiplier(_ multiplier: Double) {
        guard multiplier.isFinite, multiplier > 0 else { return }
        pointerBoostMultiplier = multiplier
    }

    func startStopTimerIfNeeded() {
        timer?.invalidate()
        timer = nil
        guard isEnabled, AccessibilityGate.isTrusted else {
            releaseAllButtons()
            lastTickTime = nil
            arrowRepeatDeadline.removeAll()
            mergePollCoordinator?.inputEngineMainTimerStoppedFromMainRunLoop()
            return
        }
        mergePollCoordinator?.inputEngineMainTimerStartedFromMainRunLoop()
        lastTickTime = nil
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        t.tolerance = 0.02
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
        releaseAllButtons()
        lastTickTime = nil
        arrowRepeatDeadline.removeAll()
        mergePollCoordinator?.inputEngineMainTimerStoppedFromMainRunLoop()
    }

    func onEnabledChanged() {
        if isEnabled {
            if AccessibilityGate.isTrusted {
                startStopTimerIfNeeded()
            } else {
                isEnabled = false
            }
        } else {
            stopTimer()
        }
    }

    private func tick() {
        guard isEnabled, AccessibilityGate.isTrusted else { return }

        mergedPollFrameIndex += 1
        let padEarly = controllerService.selectedController?.extendedGamepad
        mergePollCoordinator?.onInputEngineTimerTickFromMainRunLoop(frameIndex: mergedPollFrameIndex)

        guard let pad = padEarly else {
            releaseAllButtons()
            arrowRepeatDeadline.removeAll()
            lastTickTime = nil
            setLastTickSummaryIfChanged("No extended gamepad")
            return
        }

        let now = Date()
        let dt: TimeInterval
        if let prev = lastTickTime {
            dt = min(max(now.timeIntervalSince(prev), 1.0 / 240.0), 0.1)
        } else {
            dt = 1.0 / 60.0
        }
        lastTickTime = now

        let osk = uiState.onScreenKeyboardVisible
        let pressed: [ControllerButton: Bool] = [
            .a: pad.buttonA.isPressed, .b: pad.buttonB.isPressed,
            .x: pad.buttonX.isPressed, .y: pad.buttonY.isPressed,
            .leftStick: pad.leftThumbstickButton?.isPressed == true,
            .rightStick: pad.rightThumbstickButton?.isPressed == true,
            .leftShoulder: pad.leftShoulder.isPressed, .rightShoulder: pad.rightShoulder.isPressed,
            .leftTrigger: pad.leftTrigger.isPressed, .rightTrigger: pad.rightTrigger.isPressed,
            .dpadUp: pad.dpad.yAxis.value > dpadThreshold, .dpadDown: pad.dpad.yAxis.value < -dpadThreshold,
            .dpadLeft: pad.dpad.xAxis.value < -dpadThreshold, .dpadRight: pad.dpad.xAxis.value > dpadThreshold,
        ]
        let activeActions = Set(pressed.compactMap { button, isPressed -> ControllerAction? in
            guard isPressed, let action = buttonMappings[button], action != .none else { return nil }
            guard !osk || !button.reservedByKeyboard || action == .pointerBoost else { return nil }
            return action
        })

        // Handle stick toggle actions.
        updateToggledSticks(activeActions: activeActions)

        let dz = CGFloat(deadzone)
        let sensitivityMultiplier = activeActions.contains(.pointerBoost) ? pointerBoostMultiplier : 1
        var moved = false
        var scrolled = false
        for (stick, input) in [(ControllerStick.left, pad.leftThumbstick), (.right, pad.rightThumbstick)] {
            let x = CGFloat(input.xAxis.value)
            let y = CGFloat(input.yAxis.value)

            // Determine the effective action for this stick (considering toggles).
            let effectiveAction = getEffectiveStickAction(for: stick)

            switch effectiveAction {
            case .pointer:
                let (dx, dy) = DefaultMapping.pointerDelta(leftX: x, leftY: y, deadzone: dz, sensitivityPointsPerSecond: pointerSensitivity * sensitivityMultiplier, deltaTime: dt)
                if dx != 0 || dy != 0 { mouse.movePointer(deltaX: dx, deltaY: dy); moved = true }
            case .scroll:
                let (dx, dy) = DefaultMapping.scrollDelta(rightX: x, rightY: y, deadzone: dz, scrollSpeed: CGFloat(scrollSpeed))
                if dx != 0 || dy != 0 { mouse.scrollPixels(deltaY: dy, deltaX: dx); scrolled = true }
            case .none: break
            }
        }

        let leftClickPressed = activeActions.contains(.leftClick)
        let rightClickPressed = activeActions.contains(.rightClick)
        let middleClickPressed = activeActions.contains(.middleClick)
        updateButton(leftClickPressed, wasDown: &leftDown, down: mouse.leftMouseDown, up: mouse.leftMouseUp)
        updateButton(rightClickPressed, wasDown: &rightDown, down: mouse.rightMouseDown, up: mouse.rightMouseUp)
        updateButton(middleClickPressed, wasDown: &otherDown, down: mouse.otherMouseDown, up: mouse.otherMouseUp)
        for (action, arrow) in [(ControllerAction.arrowUp, KeyboardInjector.Arrow.up), (.arrowDown, .down), (.arrowLeft, .left), (.arrowRight, .right)] {
            fireArrowIfNeeded(action: action, pressed: activeActions.contains(action), arrow: arrow, now: now)
        }

        var parts: [String] = []
        if moved { parts.append("move") }
        if scrolled { parts.append("scroll") }
        if leftClickPressed || rightClickPressed || middleClickPressed {
            parts.append("buttons")
        }
        if !arrowRepeatDeadline.isEmpty { parts.append("arrows") }
        setLastTickSummaryIfChanged(parts.isEmpty ? "idle" : parts.joined(separator: ", "))
    }

    /// Avoid assigning `@Published` every frame when the string is unchanged (was hammering SwiftUI on slower Macs).
    private func setLastTickSummaryIfChanged(_ newValue: String) {
        guard newValue != lastTickSummary else { return }
        lastTickSummary = newValue
    }

    private func fireArrowIfNeeded(
        action: ControllerAction,
        pressed: Bool,
        arrow: KeyboardInjector.Arrow,
        now: Date
    ) {
        guard pressed else { arrowRepeatDeadline[action] = nil; return }
        if arrowRepeatDeadline[action] == nil {
            keyboard.tapArrow(arrow)
            arrowRepeatDeadline[action] = now.addingTimeInterval(dpadRepeatInitial)
            return
        }
        if let deadline = arrowRepeatDeadline[action], now >= deadline {
            keyboard.tapArrow(arrow)
            arrowRepeatDeadline[action] = now.addingTimeInterval(dpadRepeatInterval)
        }
    }

    private func updateButton(
        _ pressed: Bool,
        wasDown: inout Bool,
        down: () -> Void,
        up: () -> Void
    ) {
        if pressed && !wasDown { down() }
        if !pressed && wasDown { up() }
        wasDown = pressed
    }

    private func releaseAllButtons() {
        if leftDown { mouse.leftMouseUp(); leftDown = false }
        if rightDown { mouse.rightMouseUp(); rightDown = false }
        if otherDown { mouse.otherMouseUp(); otherDown = false }
    }

    /// Updates which sticks are currently toggled based on active toggle actions.
    private func updateToggledSticks(activeActions: Set<ControllerAction>) {
        var newToggledSticks: Set<ControllerStick> = []
        if activeActions.contains(.toggleLeftStick) {
            newToggledSticks.insert(.left)
        }
        if activeActions.contains(.toggleRightStick) {
            newToggledSticks.insert(.right)
        }
        toggledSticks = newToggledSticks
    }

    /// Returns the effective stick action, accounting for toggles.
    private func getEffectiveStickAction(for stick: ControllerStick) -> StickAction {
        let baseAction = stickMappings[stick] ?? stick.defaultAction

        guard toggledSticks.contains(stick) else { return baseAction }

        // Toggle between pointer and scroll; none stays none.
        switch baseAction {
        case .pointer: return .scroll
        case .scroll: return .pointer
        case .none: return .none
        }
    }
}
