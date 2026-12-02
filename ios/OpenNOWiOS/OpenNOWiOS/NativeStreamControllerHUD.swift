import Foundation
import CoreGraphics

enum NativeStreamControllerShortcutAction: String, Codable, CaseIterable, Identifiable {
    case none, controls, stats
    var id: String { rawValue }
    var label: String {
        switch self { case .none: return "Unassigned"; case .controls: return "Stream HUD"; case .stats: return "Toggle stats" }
    }
}

struct NativeStreamControllerShortcuts: Codable, Equatable {
    var firstButton = ""
    var secondButton = ""
    var firstAction: NativeStreamControllerShortcutAction = .controls
    var secondAction: NativeStreamControllerShortcutAction = .stats
    func action(for button: String) -> NativeStreamControllerShortcutAction {
        guard !button.isEmpty else { return .none }
        if button == firstButton { return firstAction }
        if button == secondButton { return secondAction }
        return .none
    }
}

enum NativeStreamControllerHUDCommand: Equatable { case up, down, left, right, activate, back }
struct NativeStreamControllerHUDInput: Equatable {
    let id = UUID()
    let command: NativeStreamControllerHUDCommand
}

enum NativeStreamControllerHUDRouting {
    static func direction(x: Float, y: Float) -> NativeStreamControllerHUDCommand? {
        guard x.isFinite, y.isFinite, max(abs(x), abs(y)) >= 0.6 else { return nil }
        if abs(y) >= abs(x) { return y > 0 ? .up : .down }
        return x > 0 ? .right : .left
    }
    static func gameState(_ state: NativeStreamGamepadState, captured: Bool) -> NativeStreamGamepadState {
        guard captured, state.connected else { return state }
        return NativeStreamGamepadState(controllerId: state.controllerId, buttons: 0, leftTrigger: 0,
            rightTrigger: 0, leftStickX: 0, leftStickY: 0, rightStickX: 0, rightStickY: 0, connected: true)
    }
}

enum NativeStreamControllerShortcutCapture { static var learning = false }

#if canImport(GameController)
import GameController

enum NativeStreamControllerButtonNames {
    static func buttons(_ controller: GCController) -> [(String, GCControllerButtonInput)] {
        var seen: Set<ObjectIdentifier> = []
        // Prefer an exposed rear/paddle name when aliases refer to the same input.
        return controller.physicalInputProfile.buttons.sorted {
            func rear(_ name: String) -> Bool { name.lowercased().contains("back") || name.lowercased().contains("paddle") }
            if rear($0.key) != rear($1.key) { return rear($0.key) }
            return $0.key < $1.key
        }.compactMap { name, button in
            guard seen.insert(ObjectIdentifier(button)).inserted else { return nil }
            return (name, button)
        }
    }
}
#endif

#if os(iOS)
import SwiftUI

final class NativeStreamControllerButtonLearner: ObservableObject {
    @Published var status = ""
    @Published var listening = false
    private var restorations: [() -> Void] = []
    private var timeout: Task<Void, Never>?

    func start(_ learned: @escaping (String) -> Void) {
        stop()
        let controllers = GCController.controllers()
        guard !controllers.isEmpty else { status = "Connect the controller first."; return }
        listening = true
        NativeStreamControllerShortcutCapture.learning = true
        status = "Press the back button you want to assign…"
        for controller in controllers {
            controller.handlerQueue = .main
            for (name, button) in NativeStreamControllerButtonNames.buttons(controller) {
                let old = button.pressedChangedHandler
                restorations.append { [weak button] in button?.pressedChangedHandler = old }
                button.pressedChangedHandler = { [weak self] _, _, pressed in
                    guard pressed, let self, self.listening else { return }
                    self.stop()
                    self.status = "Detected: \(name)"
                    learned(name)
                }
            }
        }
        timeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            guard let self else { return }
            self.stop()
            self.status = "No button detected. Assign the back button to an unused controller input and try again."
        }
    }
    func stop() {
        timeout?.cancel(); timeout = nil
        restorations.forEach { $0() }; restorations.removeAll()
        listening = false
        NativeStreamControllerShortcutCapture.learning = false
        status = ""
    }
}

struct NativeStreamControllerShortcutsView: View {
    @Binding var settings: AppSettings
    @StateObject private var learner = NativeStreamControllerButtonLearner()
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        Form {
            shortcut("Back button 1", first: true)
            shortcut("Back button 2", first: false)
            if !learner.status.isEmpty {
                Section {
                    Text(learner.status).foregroundStyle(.secondary)
                    if learner.listening { Button("Cancel Learning") { learner.stop() } }
                }
            }
            Section {
                DisclosureGroup("How shortcuts work") {
                    Text("Choose Learn Button, then press the button on your controller.")
                    Text("Mirrored buttons share a shortcut. Assign an unused controller input to keep it separate.")
                    Text("In the stream HUD, use the D-pad or left stick to move, A to select, B to go back, and left/right to adjust sliders.")
                }
                .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Controller Shortcuts")
        .navigationBarTitleDisplayMode(.inline)
        .buttonStyle(.borderless)
        .onDisappear { learner.stop() }
        .onChange(of: scenePhase) { phase in if phase != .active { learner.stop() } }
    }
    private func shortcut(_ title: String, first: Bool) -> some View {
        let name = first ? settings.controllerShortcuts.firstButton : settings.controllerShortcuts.secondButton
        return Section {
            LabeledContent("Assigned button", value: name.isEmpty ? "None" : name)
            Picker("Action", selection: Binding(get: {
                first ? settings.controllerShortcuts.firstAction : settings.controllerShortcuts.secondAction
            }, set: { action in
                if first { settings.controllerShortcuts.firstAction = action }
                else { settings.controllerShortcuts.secondAction = action }
            })) {
                ForEach(NativeStreamControllerShortcutAction.allCases) { Text($0.label).tag($0) }
            }
            HStack {
                Button("Learn Button") {
                    learner.start { detected in
                        if first { settings.controllerShortcuts.firstButton = detected }
                        else { settings.controllerShortcuts.secondButton = detected }
                        if first && settings.controllerShortcuts.secondButton == detected { settings.controllerShortcuts.secondButton = "" }
                        if !first && settings.controllerShortcuts.firstButton == detected { settings.controllerShortcuts.firstButton = "" }
                    }
                }.disabled(learner.listening)
                Spacer()
                Button("Clear", role: .destructive) {
                    if first { settings.controllerShortcuts.firstButton = "" }
                    else { settings.controllerShortcuts.secondButton = "" }
                }.disabled(name.isEmpty || learner.listening)
            }
        } header: {
            Text(title)
        }
    }
}

/// The in-stream HUD's D-pad focus: controls register here and the D-pad steps through them in
/// reading order. The moves themselves live in `ControllerFocusGraph`, which console mode shares.
@MainActor
final class NativeStreamControllerHUDNavigator: ObservableObject {
    private struct Handlers {
        let activate: () -> Void
        let adjust: ((Double) -> Void)?
    }
    @Published private(set) var selected: UUID?
    private var graph = ControllerFocusGraph<UUID>(navigation: .readingOrder)
    private var handlers: [UUID: Handlers] = [:]
    func register(_ id: UUID, enabled: Bool, activate: @escaping () -> Void, adjust: ((Double) -> Void)?) {
        handlers[id] = Handlers(activate: activate, adjust: adjust)
        graph.register(id, enabled: enabled, adjustable: adjust != nil)
    }
    func remove(_ id: UUID) {
        handlers[id] = nil
        graph.remove(id)
        syncSelection()
    }
    /// Keeps the frame each control was first laid out at, so scrolling the drawer does not
    /// reorder it.
    func updatePositions(_ next: [UUID: CGRect]) {
        for (id, rect) in next where graph.frame(of: id) == nil { graph.setFrame(rect, for: id) }
    }
    /// Where each control the D-pad can reach was laid out, in global coordinates.
    var focusableFrames: [CGRect] { graph.reachableFrames }
    func frame(of id: UUID) -> CGRect? { graph.frame(of: id) }
    func handle(_ command: NativeStreamControllerHUDCommand) {
        defer { syncSelection() }
        // The first press after focus was lost only selects.
        guard let current = graph.claimFocus() else { return }
        let direction: ControllerFocusGraph<UUID>.Direction
        switch command {
        case .activate: handlers[current]?.activate(); return
        case .back: return
        case .up: direction = .up
        case .down: direction = .down
        case .left: direction = .left
        case .right: direction = .right
        }
        if case let .adjust(id, delta) = graph.move(direction) { handlers[id]?.adjust?(delta) }
    }
    private func syncSelection() {
        if selected != graph.focused { selected = graph.focused }
    }
}

struct NativeStreamHUDPositions: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { _, next in next } }
}
private struct NativeStreamHUDNavigatorKey: EnvironmentKey {
    static let defaultValue: NativeStreamControllerHUDNavigator? = nil
}
private struct NativeStreamHUDFocusedKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var controllerHUDNavigator: NativeStreamControllerHUDNavigator? {
        get { self[NativeStreamHUDNavigatorKey.self] }
        set { self[NativeStreamHUDNavigatorKey.self] = newValue }
    }
    /// True inside a `controllerHUDControl` while the D-pad's focus is on it, for a control whose
    /// fill changes with focus (the console drawer's page rows).
    var controllerHUDFocused: Bool {
        get { self[NativeStreamHUDFocusedKey.self] }
        set { self[NativeStreamHUDFocusedKey.self] = newValue }
    }
}

private struct NativeStreamHUDControl: ViewModifier {
    @Environment(\.controllerHUDNavigator) private var navigator
    let radius: CGFloat
    let activate: () -> Void
    var adjust: ((Double) -> Void)?
    func body(content: Content) -> some View {
        if let navigator {
            content.modifier(NativeStreamActiveHUDControl(navigator: navigator, radius: radius, activate: activate, adjust: adjust))
        } else { content }
    }
}
/// The closures a control was last rendered with. The navigator registers a control once, when it
/// appears, so it calls through this box: a control whose action reads a value (a choice row's
/// current selection) then acts on the value shown now, not the one it first appeared with.
private final class NativeStreamHUDHandlers {
    var activate: () -> Void = {}
    var adjust: ((Double) -> Void)?
}
private struct NativeStreamActiveHUDControl: ViewModifier {
    @ObservedObject var navigator: NativeStreamControllerHUDNavigator
    @Environment(\.isEnabled) private var enabled
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowShellMode) private var shellMode
    @State private var id = UUID()
    @State private var handlers = NativeStreamHUDHandlers()
    let radius: CGFloat
    let activate: () -> Void
    let adjust: ((Double) -> Void)?
    func body(content: Content) -> some View {
        handlers.activate = activate
        handlers.adjust = adjust
        let focused = navigator.selected == id
        return content
            .environment(\.controllerHUDFocused, focused)
            .id(id)
            .background(GeometryReader { proxy in Color.clear.preference(key: NativeStreamHUDPositions.self, value: [id: proxy.frame(in: .global)]) })
            .overlay {
                if shellMode == .console {
                    // Console mode (§1.5): the console focus frame, as everywhere else in the shell.
                    Color.clear.openNowFocusFrame(radius: radius, focus: focused ? .focused : .idle, showsIdleBorder: false)
                } else {
                    // Touch focus (§1.5): a 2 pt `focus` ring 2 pt outside the control.
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(theme.focus, lineWidth: 2)
                        .padding(-2)
                        .opacity(focused ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear { register(enabled: enabled) }
            .onChange(of: enabled) { next in register(enabled: next) }
            .onDisappear { navigator.remove(id) }
    }
    private func register(enabled: Bool) {
        let handlers = handlers
        navigator.register(id, enabled: enabled, activate: { handlers.activate() },
                           adjust: adjust == nil ? nil : { handlers.adjust?($0) })
    }
}
/// Corner radii for a control's console focus frame. A capsule's is clamped to half its height.
enum NativeStreamHUDFocusRadius {
    static let standard: CGFloat = 14
    static let capsule: CGFloat = 999
}

extension View {
    /// Makes the control a D-pad stop in the stream HUD. `radius` is the control's corner radius,
    /// which the console focus frame follows (`NativeStreamHUDFocusRadius.capsule` for a capsule).
    func controllerHUDControl(radius: CGFloat = NativeStreamHUDFocusRadius.standard,
                              activate: @escaping () -> Void, adjust: ((Double) -> Void)? = nil) -> some View {
        modifier(NativeStreamHUDControl(radius: radius, activate: activate, adjust: adjust))
    }
}
#endif
