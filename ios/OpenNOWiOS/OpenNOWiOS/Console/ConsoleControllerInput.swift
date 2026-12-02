import Combine
import GameController
import QuartzCore

typealias ConsoleDirection = ControllerFocusGraph<String>.Direction

/// The controller buttons the shell listens to outside a stream (§5.5).
enum ConsoleControllerButton: CaseIterable, Hashable {
    case a
    case b
    case x
    case y
    case lb
    case rb
    case menu
    case view
}

/// What a controller did, once: a button went down, or the D-pad or left stick pointed somewhere
/// (again, while held, at the repeat rate).
enum ConsoleControllerEvent: Equatable {
    case move(ConsoleDirection)
    case press(ConsoleControllerButton)
}

/// One reading of the controllers: the buttons held and where the D-pad or left stick points.
struct ConsolePadState: Equatable {
    var buttons: Set<ConsoleControllerButton> = []
    var direction: ConsoleDirection?

    /// Stick travel below this is ignored (§5.3).
    static let deadZone: Float = 0.5

    /// The way an axis pair points, by its larger axis, or nil inside the dead zone. Up is +y, as
    /// GameController reports it.
    static func direction(x: Float, y: Float, deadZone: Float = deadZone) -> ConsoleDirection? {
        guard max(abs(x), abs(y)) >= deadZone else { return nil }
        if abs(x) > abs(y) { return x > 0 ? .right : .left }
        return y > 0 ? .up : .down
    }

    init(buttons: Set<ConsoleControllerButton> = [], direction: ConsoleDirection? = nil) {
        self.buttons = buttons
        self.direction = direction
    }

    init(gamepad: GCExtendedGamepad) {
        let pairs: [(ConsoleControllerButton, GCControllerButtonInput?)] = [
            (.a, gamepad.buttonA), (.b, gamepad.buttonB), (.x, gamepad.buttonX), (.y, gamepad.buttonY),
            (.lb, gamepad.leftShoulder), (.rb, gamepad.rightShoulder),
            (.menu, gamepad.buttonMenu), (.view, gamepad.buttonOptions),
        ]
        buttons = Set(pairs.compactMap { $0.1?.isPressed == true ? $0.0 : nil })
        direction = Self.direction(x: gamepad.dpad.xAxis.value, y: gamepad.dpad.yAxis.value)
            ?? Self.direction(x: gamepad.leftThumbstick.xAxis.value, y: gamepad.leftThumbstick.yAxis.value)
    }

    /// Several controllers act as one: any held button counts, and the first that points wins.
    func merged(with other: ConsolePadState) -> ConsolePadState {
        ConsolePadState(buttons: buttons.union(other.buttons), direction: direction ?? other.direction)
    }
}

/// Turns readings into events. The first reading after a reset is the baseline and reports
/// nothing, so connecting a controller, or one that is already held, is never input. A held
/// direction moves once, then again after 350 ms and every 90 ms after that (§5.3).
struct ConsoleInputSampler {
    static let repeatDelay: TimeInterval = 0.35
    static let repeatInterval: TimeInterval = 0.09

    private var previous: ConsolePadState?
    private var held: ConsoleDirection?
    private var nextRepeat: TimeInterval = .infinity

    mutating func reset() {
        previous = nil
        held = nil
        nextRepeat = .infinity
    }

    mutating func sample(_ state: ConsolePadState, at time: TimeInterval) -> [ConsoleControllerEvent] {
        defer { previous = state }
        guard let previous else {
            // Held at the baseline: it must be let go before it counts.
            held = state.direction
            nextRepeat = .infinity
            return []
        }
        var events = ConsoleControllerButton.allCases
            .filter { state.buttons.contains($0) && !previous.buttons.contains($0) }
            .map(ConsoleControllerEvent.press)
        if state.direction != held {
            held = state.direction
            if let direction = state.direction {
                events.append(.move(direction))
                nextRepeat = time + Self.repeatDelay
            } else {
                nextRepeat = .infinity
            }
        } else if let held, time >= nextRepeat {
            events.append(.move(held))
            nextRepeat += Self.repeatInterval
            // After a stall, carry on at the rate rather than catching up in a burst.
            if nextRepeat <= time { nextRepeat = time + Self.repeatInterval }
        }
        return events
    }
}

/// The shell's controller input outside a stream (§5.3). It reads every extended gamepad 60
/// times a second while enabled and a controller is connected, and publishes button presses and
/// moves. It reads rather than installing value handlers, so it never replaces a handler the
/// stream or the in-stream HUD set, and nothing it does survives into a stream.
///
/// The shell enables it only while no stream, queue or session sheet is up
/// (`MainTabView.synchronizeControllerInput`), and routes what it reports: in touch mode to the
/// focused card's Y shortcut (`CatalogControllerShortcutCoordinator`), in console mode to the
/// focus navigator, and in both to the console mode switch.
@MainActor
final class ConsoleControllerInput: ObservableObject {
    let events = PassthroughSubject<ConsoleControllerEvent, Never>()
    private(set) var isEnabled = false

    private var sampler = ConsoleInputSampler()
    private var controllers: Set<ObjectIdentifier> = []
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers = [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshPolling() }
            }
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        timer?.invalidate()
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        // Whatever is held when input resumes is a baseline, not a press.
        sampler.reset()
        controllers = []
        refreshPolling()
    }

    private static var gamepads: [GCController] {
        GCController.controllers().filter { $0.extendedGamepad != nil }
    }

    private func refreshPolling() {
        let shouldPoll = isEnabled && !Self.gamepads.isEmpty
        if shouldPoll, timer == nil {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.poll() }
            }
            timer.tolerance = 0.002
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !shouldPoll {
            timer?.invalidate()
            timer = nil
        }
    }

    private func poll() {
        guard isEnabled else { return }
        let pads = Self.gamepads
        let ids = Set(pads.map(ObjectIdentifier.init))
        if ids != controllers {
            // A controller came or went: start again from a baseline.
            controllers = ids
            sampler.reset()
        }
        let state = pads.compactMap(\.extendedGamepad).map(ConsolePadState.init(gamepad:))
            .reduce(ConsolePadState()) { $0.merged(with: $1) }
        for event in sampler.sample(state, at: CACurrentMediaTime()) {
            events.send(event)
        }
    }
}
