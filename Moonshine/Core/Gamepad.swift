//
//  Gamepad.swift
//  Moonshine
//
//  Reads game controllers about 60 times a second and turns presses into
//  navigation events, with auto-repeat on held directions. Polling instead
//  of value-changed handlers keeps working after the stream installs its
//  own handlers on the controllers.
//
//  The keyboard goes through the same events: arrows, Return/Space (A),
//  Escape/Delete (B), X, Y, Q/E (L1/R1) and Tab (menu). Keys typed in a
//  text field are left to the field.
//

import AppKit
import Combine
import GameController

enum PadButton: Hashable {
    case up, down, left, right
    case a, b, x, y
    case l1, r1, l2, r2
    case menu, options

    var isDirection: Bool {
        switch self {
        case .up, .down, .left, .right: return true
        default: return false
        }
    }
}

final class Gamepad: NSObject, ObservableObject {
    static let shared = Gamepad()

    /// Navigation events, delivered on the main thread.
    let events = PassthroughSubject<PadButton, Never>()

    @Published private(set) var isConnected = false
    @Published private(set) var controllerName: String?

    /// Set while streaming: the stream owns the controllers then.
    private(set) var isSuspended = false

    /// The window whose key presses become navigation events.
    weak var window: NSWindow?

    private var timer: Timer?
    private var keyMonitor: Any?
    private var previous: Set<PadButton> = []
    private var nextRepeat: [PadButton: CFTimeInterval] = [:]

    private let firstRepeatDelay: CFTimeInterval = 0.38
    private let repeatInterval: CFTimeInterval = 0.11
    private let stickThreshold: Float = 0.55

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(controllersChanged),
                           name: .GCControllerDidConnect, object: nil)
        center.addObserver(self, selector: #selector(controllersChanged),
                           name: .GCControllerDidDisconnect, object: nil)
        controllersChanged()

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let button = self.button(for: event) else { return event }
            if !event.isARepeat || button.isDirection { self.events.send(button) }
            return nil
        }
    }

    func suspend() {
        isSuspended = true
        nextRepeat.removeAll()
    }

    /// Buttons still held when coming back from the stream are ignored
    /// until they are released.
    func resume() {
        previous = pressedButtons()
        nextRepeat.removeAll()
        isSuspended = false
    }

    @objc private func controllersChanged() {
        let controllers = GCController.controllers()
        isConnected = !controllers.isEmpty
        controllerName = controllers.first?.vendorName
    }

    private func tick() {
        guard !isSuspended, NSApp.isActive, window?.isKeyWindow ?? true else {
            previous = isSuspended ? [] : pressedButtons()
            nextRepeat.removeAll()
            return
        }
        let now = pressedButtons()
        let t = CACurrentMediaTime()
        for button in now {
            if !previous.contains(button) {
                events.send(button)
                if button.isDirection { nextRepeat[button] = t + firstRepeatDelay }
            } else if let due = nextRepeat[button], t >= due {
                events.send(button)
                nextRepeat[button] = t + repeatInterval
            }
        }
        for button in previous.subtracting(now) {
            nextRepeat[button] = nil
        }
        previous = now
    }

    private func pressedButtons() -> Set<PadButton> {
        var set = Set<PadButton>()
        for controller in GCController.controllers() {
            if let pad = controller.extendedGamepad {
                read(dpad: pad.dpad, into: &set)
                read(stick: pad.leftThumbstick, into: &set)
                if pad.buttonA.isPressed { set.insert(.a) }
                if pad.buttonB.isPressed { set.insert(.b) }
                if pad.buttonX.isPressed { set.insert(.x) }
                if pad.buttonY.isPressed { set.insert(.y) }
                if pad.leftShoulder.isPressed { set.insert(.l1) }
                if pad.rightShoulder.isPressed { set.insert(.r1) }
                if pad.leftTrigger.isPressed { set.insert(.l2) }
                if pad.rightTrigger.isPressed { set.insert(.r2) }
                if pad.buttonMenu.isPressed { set.insert(.menu) }
                if pad.buttonOptions?.isPressed == true { set.insert(.options) }
            } else if let pad = controller.microGamepad {
                read(dpad: pad.dpad, into: &set)
                if pad.buttonA.isPressed { set.insert(.a) }
                if pad.buttonX.isPressed { set.insert(.b) }
                if pad.buttonMenu.isPressed { set.insert(.menu) }
            }
        }
        return set
    }

    private func read(dpad: GCControllerDirectionPad, into set: inout Set<PadButton>) {
        if dpad.up.isPressed { set.insert(.up) }
        if dpad.down.isPressed { set.insert(.down) }
        if dpad.left.isPressed { set.insert(.left) }
        if dpad.right.isPressed { set.insert(.right) }
    }

    private func read(stick: GCControllerDirectionPad, into set: inout Set<PadButton>) {
        let x = stick.xAxis.value, y = stick.yAxis.value
        // Only the dominant axis counts, so diagonals do not move twice.
        if abs(x) >= abs(y) {
            if x > stickThreshold { set.insert(.right) }
            if x < -stickThreshold { set.insert(.left) }
        } else {
            if y > stickThreshold { set.insert(.up) }
            if y < -stickThreshold { set.insert(.down) }
        }
    }

    // MARK: Keyboard

    private func button(for event: NSEvent) -> PadButton? {
        guard !isSuspended, let window, event.window === window else { return nil }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        guard modifiers.isEmpty else { return nil }

        // A text field is being edited: Escape leaves it, the rest is typing.
        if window.firstResponder is NSText {
            if event.keyCode == 53 {
                window.makeFirstResponder(nil)
                return nil
            }
            return nil
        }

        switch event.keyCode {
        case 126: return .up
        case 125: return .down
        case 123: return .left
        case 124: return .right
        case 36, 76, 49: return .a          // Return, Enter, Space
        case 53, 51: return .b              // Escape, Delete
        case 48: return .menu               // Tab
        default: break
        }
        // Letters by character, so AZERTY and QWERTY both work.
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "x": return .x
        case "y": return .y
        case "q": return .l1
        case "e": return .r1
        case "o": return .options
        default: return nil
        }
    }
}
