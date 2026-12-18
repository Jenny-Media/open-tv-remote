import SwiftUI
#if os(iOS)
import UIKit
#endif

struct CursorScreen: View {
    @Environment(AppModel.self) private var model

    var compactHeight = false
    var wide = false
    var surfaceOnly = false
    var tabletop = false
    var navigationPress: RemoteNavigationPress?
    var scrollStripOnLeading = false
    var swapSides: (() -> Void)?
    var pageIsActive: () -> Bool = { true }

    var body: some View {
        CursorControls(connected: model.state.isConnected,
                       enabled: model.supportsCursor && model.remoteInputAvailable && pageIsActive(),
                       sessionID: model.currentID, compactHeight: compactHeight, wide: wide,
                       surfaceOnly: surfaceOnly, tabletop: tabletop, navigationPress: navigationPress,
                       scrollStripOnLeading: scrollStripOnLeading,
                       swapSides: swapSides,
                       mode: Binding(get: { model.remoteStyle }, set: model.selectRemoteMode),
                       modes: model.availableRemoteModes) { command, request in
            guard pageIsActive() else { return false }
            let sent = await model.sendCursor(command, request: request)
            if case .move = command { return sent }
            if sent {
                switch request.feedback {
                case .firm:
                    if command.isContinuous { Haptics.cursorStart() }
                    else { Haptics.tap() }
                case .soft: Haptics.cursorTick()
                case .none: break
                }
            }
            return sent
        }
    }
}

private struct CursorControls: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.remoteControlScale) private var controlScale
    @AppStorage("cursor.reverseScroll.v1") private var reverseScroll = false
    @State private var sender: CursorSender
    @State private var showingCursorSettings = false
    let connected: Bool
    let enabled: Bool
    let sessionID: String?
    let compactHeight: Bool
    let wide: Bool
    let surfaceOnly: Bool
    let tabletop: Bool
    let navigationPress: RemoteNavigationPress?
    let scrollStripOnLeading: Bool
    let swapSides: (() -> Void)?
    @Binding var mode: RemoteControlMode
    let modes: [RemoteControlMode]

    private var inputEnabled: Bool { enabled && scenePhase == .active && !showingCursorSettings }

    init(connected: Bool, enabled: Bool, sessionID: String?, compactHeight: Bool = false,
         wide: Bool = false, surfaceOnly: Bool = false, tabletop: Bool = false,
         navigationPress: RemoteNavigationPress? = nil,
         scrollStripOnLeading: Bool = false,
         swapSides: (() -> Void)? = nil,
         mode: Binding<RemoteControlMode> = .constant(.cursor), modes: [RemoteControlMode] = RemoteControlMode.allCases,
         send: @escaping (CursorCommand, RemoteInputRequest) async -> Bool) {
        self.connected = connected
        self.enabled = enabled
        self.sessionID = sessionID
        self.compactHeight = compactHeight
        self.wide = wide
        self.surfaceOnly = surfaceOnly
        self.tabletop = tabletop
        self.navigationPress = navigationPress
        self.scrollStripOnLeading = scrollStripOnLeading
        self.swapSides = swapSides
        self._mode = mode
        self.modes = modes
        _sender = State(initialValue: CursorSender(send: send,
            speed: UserDefaults.standard.object(forKey: "cursor.speed.v2") as? Double ?? CursorMotion.defaultSpeed,
            saveSpeed: { UserDefaults.standard.set($0, forKey: "cursor.speed.v2") }))
    }

    var body: some View {
        RemoteModeLayout(spacing: compactHeight ? 8 : wide ? 16 : 12) {
            if !tabletop {
                HStack(spacing: 8) {
                    RemoteNavigationRow(selection: $mode, modes: modes, enabled: enabled,
                                        back: { press(.back) }, home: { press(.home) })
                }
            }
        } controls: {
            #if os(iOS)
            TrackpadWithBackBar(enabled: inputEnabled, identifier: "lgCursorBack", back: { press(.back) }) {
                controlSurface
            }
            #else
            if surfaceOnly || tabletop {
                controlSurface
            } else if compactHeight {
                HStack(spacing: 16) {
                    controlSurface
                    settingsScroll.frame(maxWidth: 250)
                }
            } else {
                VStack(spacing: 12) {
                    if dynamicTypeSize.isAccessibilitySize {
                        // Keep scrollable settings outside the pointer's gesture surface.
                        controlSurface
                        settingsScroll
                    } else {
                        controlSurface
                        HStack(spacing: 12) {
                            actions
                            cursorSettingsButton
                        }
                    }
                }
            }
            #endif
        }
        .foregroundStyle(Theme.label)
        .padding(.bottom, 12)
        #if os(macOS)
        .frame(maxWidth: wide || tabletop ? .infinity : 600, maxHeight: .infinity)
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .onChange(of: enabled) { _, _ in sender.stop() }
        .onChange(of: navigationPress) { _, request in
            if let request { press(request.key == .back ? .back : .home) }
        }
        .onChange(of: sessionID) { _, _ in sender.stop() }
        .onChange(of: scrollStripOnLeading) { _, _ in sender.stop() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { sender.stop() } }
        .onDisappear { sender.stop() }
        .sheet(isPresented: $showingCursorSettings) {
            NavigationStack {
                Form {
                    Section { preferences } footer: {
                        if surfaceOnly { Text(scrollHint) }
                    }
                    if let swapSides {
                        Section {
                            Button("Swap Sides", systemImage: "arrow.left.arrow.right") {
                                Haptics.tap()
                                showingCursorSettings = false
                                swapSides()
                            }
                            .accessibilityIdentifier("ipadCursorSwapSides")
                        }
                    }
                }
                .formStyle(.grouped)
                .navigationTitle("Cursor Settings")
                .duoVolumeToolbar()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showingCursorSettings = false }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 350, minHeight: 210)
            #endif
        }
    }

    private var settingsScroll: some View {
        ScrollView {
            VStack(spacing: 16) {
                actions
                cursorSettingsButton
            }
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var controlSurface: some View {
        HStack(spacing: scrollStripSpacing) {
            if scrollStripOnLeading && !tabletop { scrollColumn }
            touchpad
            if !scrollStripOnLeading || tabletop { scrollColumn }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(macOS)
        .frame(minHeight: compactHeight ? 108 : dynamicTypeSize.isAccessibilitySize ? 220 : 180)
        #endif
    }

    private let scrollStripSpacing: CGFloat = 12
    private var scrollStripWidth: CGFloat { dynamicTypeSize.isAccessibilitySize ? 140 : 56 * controlScale }

    private var scrollColumn: some View {
        VStack(spacing: 6) {
            #if os(iOS)
            cursorSettingsButton
            #endif
            CursorScrollStrip(enabled: inputEnabled, compact: tabletop, activity: sender.scrollActivity,
                              scroll: { scroll(0, $0) }, release: { sender.release() })
                .id(sessionID)
        }
        .frame(width: scrollStripWidth)
    }

    private var cursorSettingsButton: some View {
        Button {
            sender.stop()
            showingCursorSettings = true
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 18 * controlScale, weight: .semibold))
                #if os(iOS)
                .frame(width: scrollStripWidth, height: (compactHeight ? 44 : 54) * controlScale)
                #else
                .frame(width: 52 * controlScale, height: 56 * controlScale)
                #endif
                .background(KeySurface(shape: RoundedRectangle(cornerRadius: 18)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cursor Settings")
        .accessibilityIdentifier("lgCursorSettings")
    }

    private var preferences: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Cursor speed")
                Spacer()
                Text("\(Int(sender.speed))×").monospacedDigit()
            }
            .font(.subheadline.weight(.medium))
            Slider(value: Binding(get: { sender.speed }, set: { sender.setSpeed($0) }), in: CursorMotion.speedRange, step: 4)
                .accessibilityLabel("Cursor speed")
            Toggle("Reverse scrolling", isOn: $reverseScroll)
                .font(.subheadline)
                .onChange(of: reverseScroll) { _, _ in sender.release() }
        }
    }

    @ViewBuilder private var actions: some View {
        #if os(iOS)
        action("Back", symbol: "arrow.uturn.backward", command: .back)
        #else
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 12) {
                action("Back", symbol: "arrow.uturn.backward", command: .back)
                action("Click", symbol: "cursorarrow.click", command: .click)
            }
        } else {
            HStack(spacing: 12) {
                action("Back", symbol: "arrow.uturn.backward", command: .back)
                action("Click", symbol: "cursorarrow.click", command: .click)
            }
        }
        #endif
    }

    private var status: String {
        if !connected { return String(localized: "Choose or reconnect to your TV above.") }
        if sender.unavailable { return String(localized: "Cursor not ready. Try again, or reconnect above.") }
        return scrollHint
    }

    private var scrollHint: String {
        #if os(iOS)
        return String(localized: "Scroll with two fingers or the side strip")
        #else
        return String(localized: "Click and drag the side strip to scroll")
        #endif
    }

    private var touchpad: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 30).fill(Theme.well)
            RoundedRectangle(cornerRadius: 30).strokeBorder(Theme.accent.opacity(0.2))
            ViewThatFits(in: .vertical) {
                VStack(spacing: 12) {
                    Image(systemName: "hand.draw").font(.system(size: 48, weight: .light))
                        .foregroundStyle(Theme.secondary.opacity(0.6))
                        .accessibilityHidden(true)
                    touchpadHint
                }
                touchpadHint
            }
            .padding(12)
            .allowsHitTesting(false)
            #if os(iOS)
            CursorTouchpad(enabled: inputEnabled,
                           move: { dx, dy in move(dx, dy) },
                           scroll: { dx, dy in scroll(dx, dy) },
                           click: { press(.click) }, release: { sender.release() })
                .id(sessionID)
                .accessibilityIdentifier("lgCursorTouchpad")
            #else
            MacCursorTouchpad(enabled: inputEnabled,
                              move: { dx, dy in move(dx, dy) },
                              click: { press(.click) }, release: { sender.release() })
                .id(sessionID)
                .accessibilityIdentifier("lgCursorTouchpad")
            #endif
        }
        .clipShape(RoundedRectangle(cornerRadius: 30))
    }

    private var touchpadHint: some View {
        VStack(spacing: 5) {
            if connected && !sender.unavailable {
                #if os(macOS)
                let hint: LocalizedStringResource = "Click and drag to move · Click to select"
                #else
                let hint: LocalizedStringResource = "Drag to move · Tap to click"
                #endif
                Text(hint)
                    .font(.subheadline.weight(.medium))
            }
            Text(status)
                .font(.footnote)
                .foregroundStyle(sender.unavailable ? Theme.power : Theme.secondary)
        }
        .multilineTextAlignment(.center)
    }

    private func action(_ title: LocalizedStringKey, symbol: String, command: CursorCommand) -> some View {
        Button {
            press(command)
        } label: {
            Label(title, systemImage: symbol)
                .font(.system(.body, design: .rounded).weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(RoundedRectangle(cornerRadius: 18).fill(Theme.keyTop))
        }
        .buttonStyle(.plain).disabled(!enabled)
    }

    private func move(_ dx: Double, _ dy: Double) {
        guard inputEnabled else { return }
        sender.drag(dx: dx, dy: dy)
    }

    private func scroll(_ dx: Double, _ dy: Double) {
        guard inputEnabled else { return }
        if case let .scroll(x, y)? = CursorMotion.scroll(dx: dx, dy: dy, reversed: reverseScroll) {
            sender.scroll(dx: x, dy: y)
        }
    }

    private func press(_ command: CursorCommand) {
        guard inputEnabled else { return }
        sender.press(command)
    }
}

private struct CursorScrollStrip: View {
    let enabled: Bool
    let compact: Bool
    let activity: Int
    let scroll: (Double) -> Void
    let release: () -> Void
    @State private var previous: CGFloat?
    @State private var ignoreUntilLift = false
    @State private var highlighting = false
    @GestureState private var touching = false

    private var scrollAccessibilityHint: LocalizedStringResource {
        #if os(macOS)
        "Adjust the strip to scroll the TV content under the pointer."
        #else
        "Slide up or down to scroll the TV content under the pointer."
        #endif
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: compact ? 6 : 12) {
                Image(systemName: "chevron.up").font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 0)
                Capsule().fill(Theme.accent.opacity(highlighting && enabled ? 0.9 : 0.35))
                    .frame(width: 8, height: 50)
                Text("Scroll").font(.caption2.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 16, weight: .semibold))
            }
            .padding(.vertical, compact ? 10 : 20)
            Image(systemName: "arrow.up.and.down")
                .foregroundStyle(highlighting && enabled ? Theme.accent : Theme.secondary)
        }
        .foregroundStyle(Theme.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 25).fill(Theme.well))
        .overlay(RoundedRectangle(cornerRadius: 25).strokeBorder(Theme.accent.opacity(highlighting && enabled ? 0.4 : 0.12)))
        .contentShape(RoundedRectangle(cornerRadius: 25))
        .gesture(DragGesture(minimumDistance: 0)
            .updating($touching) { _, active, _ in active = true }
            .onChanged { value in
                guard enabled, !ignoreUntilLift else { return }
                if previous == nil { release() }
                scroll(Double(value.translation.height - (previous ?? 0)))
                previous = value.translation.height
            }
            .onEnded { _ in endContact() })
        .onChange(of: touching) { _, active in if !active { endContact() } }
        .onChange(of: activity) { _, _ in highlighting = enabled && touching && !ignoreUntilLift }
        .task(id: activity) {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            highlighting = false
        }
        .onChange(of: enabled) { _, _ in
            ignoreUntilLift = touching
            highlighting = false
            previous = nil
            release()
        }
        .onDisappear { release() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scroll strip")
        .accessibilityHint(Text(scrollAccessibilityHint))
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            release()
            switch direction {
            case .increment: scroll(-18)
            case .decrement: scroll(18)
            @unknown default: break
            }
        }
    }

    private func endContact() {
        previous = nil
        ignoreUntilLift = false
        highlighting = false
        release()
    }
}

#if os(iOS)
/// Native recognizers distinguish pointer movement, two-finger scrolling and a tap.
/// A cancelled/scrolling gesture must never turn into a pointer click.
private final class CursorAccessibleView: UIView {
    var activate: (() -> Bool)?
    override func accessibilityActivate() -> Bool { activate?() ?? false }
}

private struct CursorTouchpad: UIViewRepresentable {
    let enabled: Bool
    let move: (Double, Double) -> Void
    let scroll: (Double, Double) -> Void
    let click: () -> Void
    let release: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = CursorAccessibleView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        let move = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.move(_:)))
        move.minimumNumberOfTouches = 1
        move.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.scroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.click(_:)))
        tap.require(toFail: move)
        tap.require(toFail: scroll)
        for recognizer in [move, scroll, tap] { view.addGestureRecognizer(recognizer) }
        view.isAccessibilityElement = true
        view.accessibilityTraits = .button
        view.accessibilityLabel = String(localized: "LG cursor touchpad")
        view.accessibilityHint = String(localized: "Use Actions to move the pointer or scroll. Double-tap to click.")
        let coordinator = context.coordinator
        view.activate = { [weak coordinator] in coordinator?.accessibleClick() ?? false }
        view.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "Move pointer up"), target: coordinator, selector: #selector(Coordinator.accessibleUp(_:))),
            UIAccessibilityCustomAction(name: String(localized: "Move pointer down"), target: coordinator, selector: #selector(Coordinator.accessibleDown(_:))),
            UIAccessibilityCustomAction(name: String(localized: "Move pointer left"), target: coordinator, selector: #selector(Coordinator.accessibleLeft(_:))),
            UIAccessibilityCustomAction(name: String(localized: "Move pointer right"), target: coordinator, selector: #selector(Coordinator.accessibleRight(_:))),
            UIAccessibilityCustomAction(name: String(localized: "Scroll up"), target: coordinator, selector: #selector(Coordinator.accessibleScrollUp(_:))),
            UIAccessibilityCustomAction(name: String(localized: "Scroll down"), target: coordinator, selector: #selector(Coordinator.accessibleScrollDown(_:)))
        ]
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
        view.isUserInteractionEnabled = enabled
        view.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        for recognizer in view.gestureRecognizers ?? [] where recognizer.isEnabled != enabled {
            recognizer.isEnabled = enabled
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.parent.release() }

    final class Coordinator: NSObject {
        var parent: CursorTouchpad
        init(_ parent: CursorTouchpad) { self.parent = parent }

        @objc func move(_ pan: UIPanGestureRecognizer) { handle(pan, scrolling: false) }
        @objc func scroll(_ pan: UIPanGestureRecognizer) { handle(pan, scrolling: true) }
        @objc func click(_ tap: UITapGestureRecognizer) {
            if parent.enabled, tap.state == .ended { parent.click() }
        }

        func accessibleClick() -> Bool {
            guard parent.enabled else { return false }
            parent.click()
            return true
        }

        @objc func accessibleUp(_ action: UIAccessibilityCustomAction) -> Bool { nudge(0, -4) }
        @objc func accessibleDown(_ action: UIAccessibilityCustomAction) -> Bool { nudge(0, 4) }
        @objc func accessibleLeft(_ action: UIAccessibilityCustomAction) -> Bool { nudge(-4, 0) }
        @objc func accessibleRight(_ action: UIAccessibilityCustomAction) -> Bool { nudge(4, 0) }
        @objc func accessibleScrollUp(_ action: UIAccessibilityCustomAction) -> Bool { scrollStep(-18) }
        @objc func accessibleScrollDown(_ action: UIAccessibilityCustomAction) -> Bool { scrollStep(18) }

        private func nudge(_ dx: Double, _ dy: Double) -> Bool {
            guard parent.enabled else { return false }
            parent.release()
            parent.move(dx, dy)
            return true
        }

        private func scrollStep(_ dy: Double) -> Bool {
            guard parent.enabled else { return false }
            parent.release()
            parent.scroll(0, dy)
            return true
        }

        private func handle(_ pan: UIPanGestureRecognizer, scrolling: Bool) {
            guard parent.enabled else { parent.release(); return }
            switch pan.state {
            case .began, .changed:
                if pan.state == .began { parent.release() }
                let delta = pan.translation(in: pan.view)
                pan.setTranslation(.zero, in: pan.view)
                if scrolling { parent.scroll(Double(delta.x), Double(delta.y)) }
                else {
                    parent.move(Double(delta.x), Double(delta.y))
                }
            case .ended, .cancelled, .failed: parent.release()
            default: break
            }
        }
    }
}
#else
private struct MacCursorTouchpad: View {
    let enabled: Bool
    let move: (Double, Double) -> Void
    let click: () -> Void
    let release: () -> Void
    @State private var previous: CGSize = .zero
    @State private var dragging = false
    @State private var ignoreUntilLift = false

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .onChanged { value in
                    dragging = true
                    guard enabled, !ignoreUntilLift else { return }
                    let dx = Double(value.translation.width - previous.width)
                    let dy = Double(value.translation.height - previous.height)
                    move(dx, dy)
                    previous = value.translation
                }
                .onEnded { _ in
                    previous = .zero
                    dragging = false
                    ignoreUntilLift = false
                    release()
                }
                .exclusively(before: TapGesture().onEnded { if enabled { click() } }))
            .onChange(of: enabled) { _, _ in
                ignoreUntilLift = dragging
                previous = .zero
                release()
            }
            .accessibilityLabel("LG cursor touchpad")
    }
}
#endif

#Preview("LG cursor") {
    CursorControls(connected: true, enabled: true, sessionID: "preview") { _, _ in true }
        .frame(width: 390, height: 844)
}
