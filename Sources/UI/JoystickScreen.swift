import SwiftUI

struct JoystickScreen: View {
    @Environment(AppModel.self) private var model

    var compactHeight = false
    var showsNavigation = true
    var navigationPress: RemoteNavigationPress?
    var pageIsActive: () -> Bool = { true }

    var body: some View {
        JoystickControls(tvName: model.current?.name ?? String(localized: "No TV selected"),
                         connected: model.state.isConnected, enabled: model.remoteInputAvailable && pageIsActive(),
                         sessionID: model.currentID, inputLog: inputLog, compactHeight: compactHeight,
                         showsNavigation: showsNavigation,
                         navigationPress: navigationPress,
                         mode: Binding(get: { model.remoteStyle }, set: model.selectRemoteMode),
                         modes: model.availableRemoteModes) { key, request in
            guard model.remoteInputAvailable, pageIsActive(), model.navigationStyle == .eyesFree,
                  !request.isCancelled else { return }
            switch request.feedback {
            case .firm:
                switch key {
                case .up, .down, .left, .right: Haptics.joystickStart()
                case .select: Haptics.tick()
                default: Haptics.tap()
                }
            case .soft:
                let recordDispatch = request.onDispatch
                request.onDispatch = {
                    recordDispatch?()
                    Haptics.repeatTick()
                }
            case .none: break
            }
            await model.pressInteractively(key, request: request)
        }
    }

    private var inputLog: String? {
        #if DEBUG
        if DemoMode.isEnabled && UserDefaults.standard.bool(forKey: "demoInputLog") {
            return "\(model.demoInputCount):\(model.demoLastInput)"
        }
        #endif
        return nil
    }
}

private struct JoystickControls: View {
    @Environment(\.scenePhase) private var scenePhase
    let tvName: String
    let connected: Bool
    let enabled: Bool
    let sessionID: String?
    let inputLog: String?
    let compactHeight: Bool
    let showsNavigation: Bool
    let navigationPress: RemoteNavigationPress?
    @Binding var mode: RemoteControlMode
    let modes: [RemoteControlMode]
    @State private var input = JoystickGesture()
    @State private var sender: JoystickSender
    @GestureState private var touching = false
    @State private var ignoreUntilLift = false

    init(tvName: String, connected: Bool, enabled: Bool, sessionID: String?, inputLog: String? = nil, compactHeight: Bool = false,
         showsNavigation: Bool = true, navigationPress: RemoteNavigationPress? = nil,
         mode: Binding<RemoteControlMode> = .constant(.eyesFree), modes: [RemoteControlMode] = RemoteControlMode.allCases,
         send: @escaping (RemoteKey, RemoteInputRequest) async -> Void) {
        self.tvName = tvName
        self.connected = connected
        self.enabled = enabled
        self.sessionID = sessionID
        self.inputLog = inputLog
        self.compactHeight = compactHeight
        self.showsNavigation = showsNavigation
        self.navigationPress = navigationPress
        self._mode = mode
        self.modes = modes
        _sender = State(initialValue: JoystickSender(send: send))
    }

    var body: some View {
        RemoteModeLayout(spacing: compactHeight ? 8 : 12) {
            if showsNavigation {
                RemoteNavigationRow(selection: $mode, modes: modes, enabled: enabled,
                                    back: { press(.back) }, home: { press(.home) })
            }
        } controls: {
            joystickSurface
        }
        .foregroundStyle(Theme.label)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .onChange(of: touching) { _, active in
            if !active { endContact() }
        }
        .onChange(of: enabled) { _, _ in cancel() }
        .onChange(of: navigationPress) { _, request in
            if let request { press(request.key) }
        }
        .onChange(of: sessionID) { _, _ in cancel() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { cancel() } }
        .onDisappear { cancel() }
    }

    @ViewBuilder private var joystickSurface: some View {
        #if os(iOS)
        TrackpadWithBackBar(enabled: enabled, identifier: "eyesFreeBack", back: { press(.back) }) {
            VStack(spacing: 6) {
                surface
                inputLogView
            }
        }
        #else
        VStack(spacing: compactHeight ? 6 : 16) {
            surface.frame(minHeight: compactHeight ? 108 : 160)
            inputLogView
            if !compactHeight {
                TrackpadBackButton(height: 80, enabled: enabled, identifier: "eyesFreeBack", back: { press(.back) })
            }
        }
        #endif
    }

    @ViewBuilder private var inputLogView: some View {
        if let inputLog {
            Text(inputLog).font(.caption.monospaced()).accessibilityIdentifier("eyesFreeInputLog")
        }
    }

    private var movementHint: LocalizedStringResource {
        #if os(macOS)
        "Click and drag to move · Click for OK"
        #else
        "Drag to move · Tap for OK"
        #endif
    }

    private var movementAccessibilityHint: LocalizedStringResource {
        #if os(macOS)
        "Use the move actions to change direction. Activate for OK."
        #else
        "Drag in a direction and hold to repeat. A short tap selects. Lift to stop."
        #endif
    }

    private var surface: some View {
            GeometryReader { geo in
                ZStack {
                    RoundedRectangle(cornerRadius: 32).fill(Theme.well)
                    RoundedRectangle(cornerRadius: 32).strokeBorder(Theme.accent.opacity(enabled ? 0.18 : 0.05))
                    if let origin = input.origin {
                        stick.position(origin)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "hand.draw").font(.system(size: 48, weight: .light))
                            Text(connected ? movementHint : "Connect to a TV to start")
                                .font(.subheadline.weight(enabled ? .medium : .regular))
                                .foregroundStyle(enabled ? Theme.label : Theme.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 8)
                        }
                        .foregroundStyle(Theme.secondary)
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                    if touching && enabled {
                        VStack {
                            Text(input.direction?.accessibilityName ?? String(localized: "Rest to pause"))
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                                .padding(.top, 12)
                            Spacer()
                        }
                    }
            }
            .clipped()
            .contentShape(RoundedRectangle(cornerRadius: 32))
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($touching) { _, active, _ in active = true }
                .onChanged { value in
                    guard enabled, scenePhase == .active, !ignoreUntilLift else { return }
                    let previous = input.direction
                    input.update(start: value.startLocation, location: value.location,
                                 time: value.time.timeIntervalSinceReferenceDate)
                    if previous != input.direction { sender.hold(input.direction) }
                }
                .onEnded { value in
                    guard enabled, scenePhase == .active else { cancel(); return }
                    guard !ignoreUntilLift else { endContact(); return }
                    let select = input.finish(location: value.location, time: value.time.timeIntervalSinceReferenceDate)
                    sender.release()
                    if select { sender.press(.select) }
                })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Floating directional stick")
        .accessibilityHint(Text(movementAccessibilityHint))
        .accessibilityValue(connected ? (input.direction?.accessibilityName ?? String(localized: "Ready")) : String(localized: "Not connected"))
        .accessibilityHidden(connected && !enabled)
        .accessibilityIdentifier("eyesFreeStick")
        .accessibilityAction { press(.select) }
        .accessibilityActions {
            Button("Move up") { press(.up) }
            Button("Move down") { press(.down) }
            Button("Move left") { press(.left) }
            Button("Move right") { press(.right) }
        }
    }

    private var stick: some View {
        let offset = input.offset
        let distance = hypot(offset.width, offset.height)
        let scale = distance > 52 ? 52 / distance : 1
        return ZStack {
            Circle().fill(Theme.accent.opacity(0.05)).frame(width: 144, height: 144)
            Circle().strokeBorder(Theme.accent.opacity(0.28), lineWidth: 2).frame(width: 144, height: 144)
            Circle().strokeBorder(Theme.secondary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                .frame(width: 48, height: 48)
            Circle().fill(Theme.accent.opacity(input.direction == nil ? 0.35 : 0.85))
                .frame(width: 56, height: 56)
                .offset(x: offset.width * scale, y: offset.height * scale)
        }
    }

    private func press(_ key: RemoteKey) {
        guard enabled, scenePhase == .active else { return }
        ignoreUntilLift = touching
        input.cancel()
        sender.press(key)
    }

    private func endContact() {
        input.cancel()
        sender.release()
        ignoreUntilLift = false
    }

    private func cancel() {
        ignoreUntilLift = touching
        input.cancel()
        sender.stop()
    }
}

#Preview("Eyes-free") {
    JoystickControls(tvName: "Living Room TV", connected: true, enabled: true, sessionID: "preview") { _, _ in }
        .frame(width: 390, height: 844)
}

#Preview("Not connected") {
    JoystickControls(tvName: "Living Room TV", connected: false, enabled: false, sessionID: "preview") { _, _ in }
        .frame(width: 390, height: 844)
}
