import SwiftUI

enum BookCompanionPage {
    case remote
    case watch
    case apps(returnToWatch: Bool)

    mutating func showApps() {
        switch self {
        case .remote: self = .apps(returnToWatch: false)
        case .watch: self = .apps(returnToWatch: true)
        case .apps: break
        }
    }
}

#if os(iOS) && compiler(>=6.4) && !IPHONE_SDK_27_0
@available(iOS 27.1, *)
extension GeometryProxy {
    func duoWindowLayout(bookRemoteOnRight: Bool = false) -> RemoteWindowLayout {
        RemoteWindowLayout(size: size,
                           division: reservedRegions(kind: .division).first?.frame,
                           occlusions: reservedRegions(kind: .occlusion).map(\.frame),
                           bookRemoteOnRight: bookRemoteOnRight)
    }
}
#endif

struct RemoteScreen: View {
    @Environment(AppModel.self) private var model
    var usesSystemToolbar = false
    var pageIsActive: () -> Bool = { true }
    var bookPage: Binding<BookCompanionPage> = .constant(.remote)
    private var mode: PadMode {
        switch model.remoteControlMode {
        case .keyboard: .keyboard
        case .keypad: .keypad
        default: .dpad
        }
    }
    @FocusState private var focused: Bool
    @State private var heldHardwareKeys: Set<Character> = []
    @Environment(\.layoutDirection) private var layoutDirection
    #if os(iOS)
    @AppStorage("duo.bookRemoteOnRight") private var bookRemoteOnRight = false
    @AppStorage("ipad.remoteOnRight") private var tabletRemoteOnRight = false
    @State private var tabletopKeyboardHeaderHeight: CGFloat = 144
    @State private var hidesNativeKeyboard = false
    @State private var pendingNativeKeyboard: PendingNativeKeyboard?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    private let tabletColumnSpacing: CGFloat = 24

    private struct PendingNativeKeyboard {
        let deviceID: String
        let deadline: ContinuousClock.Instant
        var commands: [NativeRemoteKeyboard.Command]
    }
    #endif

    var body: some View {
        let controlMode = model.remoteControlMode
        let deviceID = model.currentID
        Group {
            #if os(iOS)
            adaptiveRemote
            #else
            remote(showHeader: true, tabletop: false)
            #endif
        }
        .environment(\.remoteRepeatIsCurrent, { requiresCurrentConnection in
            model.remoteControlMode == controlMode && model.currentID == deviceID && pageIsActive() &&
                model.remoteCommandsAvailable && (!requiresCurrentConnection || !model.isConnectionPaused)
        })
        .background(Theme.background.ignoresSafeArea())
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: [.down, .repeat, .up], action: handleHardwareKey)
        .onAppear { focused = true }
        .onDisappear { model.typed = "" }
        .onChange(of: mode) { oldMode, _ in
            if oldMode == .keyboard { model.typed = "" }
            #if os(iOS)
            hidesNativeKeyboard = false
            if oldMode == .keyboard { focused = true }
            #endif
        }
        .onChange(of: focused) { _, _ in heldHardwareKeys.removeAll() }
        .onChange(of: model.remoteCommandsAvailable) { _, _ in heldHardwareKeys.removeAll() }
    }

    #if os(iOS)
    private var nativeKeyboardIsActive: Bool {
        if case .pairing = model.state { return false }
        return mode == .keyboard && pageIsActive() && scenePhase == .active &&
            model.remoteCommandsAvailable && !hidesNativeKeyboard
    }

    private var nativeKeyboardInput: some View {
        let deviceID = model.currentID
        return NativeRemoteKeyboard(isActive: nativeKeyboardIsActive, onDismiss: {
            if UIDevice.current.userInterfaceIdiom == .pad && nativeKeyboardIsActive {
                hidesNativeKeyboard = true
            }
        }) { command in
            guard let deviceID, self.model.currentID == deviceID, nativeKeyboardIsActive else { return }
            sendNativeKeyboardCommand(command, deviceID: deviceID)
        }
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .id(deviceID)
        .onChange(of: model.state) { _, _ in flushPendingNativeKeyboard() }
        .onChange(of: nativeKeyboardIsActive) { _, active in
            if !active { pendingNativeKeyboard = nil }
        }
        .onChange(of: model.currentID) { _, _ in pendingNativeKeyboard = nil }
        .onDisappear { pendingNativeKeyboard = nil }
    }

    private func sendNativeKeyboardCommand(_ command: NativeRemoteKeyboard.Command, deviceID: String) {
        if model.isConnectionPaused {
            // Retain deliberate typing only while this keyboard's reconnect is in flight.
            pendingNativeKeyboard = PendingNativeKeyboard(deviceID: deviceID, deadline: .now + .seconds(4),
                                                          commands: [command])
            model.reconnect()
            flushPendingNativeKeyboard()
        } else if model.state.isConnected {
            flushPendingNativeKeyboard()
            command.send(to: model)
        } else if model.state == .connecting, let pendingNativeKeyboard,
                  pendingNativeKeyboard.deviceID == deviceID, pendingNativeKeyboard.deadline > .now,
                  pendingNativeKeyboard.commands.count < 64 {
            self.pendingNativeKeyboard?.commands.append(command)
        }
    }

    private func flushPendingNativeKeyboard() {
        guard let pending = pendingNativeKeyboard else { return }
        guard nativeKeyboardIsActive, model.currentID == pending.deviceID, pending.deadline > .now,
              !model.isConnectionPaused else {
            pendingNativeKeyboard = nil
            return
        }
        guard model.state != .connecting else { return }
        pendingNativeKeyboard = nil
        if model.state.isConnected {
            for command in pending.commands { command.send(to: model) }
        }
    }

    private func nativeKeyboardControls(maximumPadSize: CGFloat = 176) -> some View {
        GeometryReader { geometry in
            let buttonWidth: CGFloat = 68
            let buttonSpacing: CGFloat = 8
            let compactKeySize: CGFloat = 44
            let compactSpacing: CGFloat = 4
            let shortTablet = UIDevice.current.userInterfaceIdiom == .pad && geometry.size.height < 100
            if shortTablet && geometry.size.height < 88 &&
                geometry.size.width >= 7 * compactKeySize + 6 * compactSpacing {
                HStack(spacing: compactSpacing) {
                    nativeKeyboardDirectionButton(.left, symbol: "chevron.left", size: compactKeySize)
                    nativeKeyboardDirectionButton(.up, symbol: "chevron.up", size: compactKeySize)
                    KeyCap(shape: Circle(), accessibilityLabel: "OK") {
                        model.press(.select)
                    } label: {
                        Text("OK").font(.system(size: 16, weight: .bold, design: .rounded))
                    }
                    .frame(width: compactKeySize, height: compactKeySize)
                    nativeKeyboardDirectionButton(.down, symbol: "chevron.down", size: compactKeySize)
                    nativeKeyboardDirectionButton(.right, symbol: "chevron.right", size: compactKeySize)
                    nativeKeyboardEditingButtons(width: compactKeySize)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shortTablet {
                let groupSpacing: CGFloat = 12
                let editingWidth = 2 * buttonWidth + buttonSpacing
                // The D-pad backing extends six points beyond the controls on each edge.
                let padSpace = geometry.size.width - editingWidth - groupSpacing
                let size = max(0, min(maximumPadSize, geometry.size.height - 12, padSpace - 12))
                HStack(spacing: groupSpacing) {
                    DPadView()
                        .frame(width: size, height: size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack(spacing: buttonSpacing) {
                        nativeKeyboardEditingButtons(width: buttonWidth)
                    }
                }
            } else {
                let size = min(maximumPadSize, geometry.size.height, max(0, geometry.size.width - 2 * (buttonWidth + 20)))
                DPadView()
                    .frame(width: size, height: size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .trailing) {
                        VStack(spacing: buttonSpacing) {
                            nativeKeyboardEditingButtons(width: buttonWidth)
                        }
                    }
            }
        }
        .frame(maxWidth: max(440, maximumPadSize + 176))
    }

    private func nativeKeyboardDirectionButton(_ key: RemoteKey, symbol: String, size: CGFloat) -> some View {
        RemoteKeyButton(key: key, symbol: symbol, repeats: true)
            .frame(width: size, height: size)
    }

    @ViewBuilder private func nativeKeyboardEditingButtons(width: CGFloat) -> some View {
        KeyboardClearButton().frame(width: width, height: 44)
        Button {
            hidesNativeKeyboard.toggle()
        } label: {
            Image(systemName: hidesNativeKeyboard ? "keyboard" : "keyboard.chevron.compact.down")
                .frame(width: width, height: 44)
                .background(KeySurface(shape: RoundedRectangle(cornerRadius: 12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hidesNativeKeyboard ? "Show keyboard" : "Hide keyboard")
        .accessibilityIdentifier("remoteNativeKeyboardToggle")
    }

    private var adaptiveRemote: some View {
        GeometryReader { geometry in
            let layout = windowLayout(in: geometry)
            let tabletop = layout.arrangement == .tabletop
            let book = layout.arrangement == .book
            let tablet = UIDevice.current.userInterfaceIdiom == .pad
            let tabletopTyping = tabletop && mode == .keyboard
            let showsNativeKeyboard = mode == .keyboard && !usesSystemToolbar &&
                layout.arrangement == .compact && model.typesLive
            let wide = UIDevice.current.userInterfaceIdiom == .phone && usesSystemToolbar && layout.hasWideFlatSurface
            let phoneKeyboardLayout: KeyboardPadView.PhoneLayout = switch layout.arrangement {
            case .compact where layout.isFlat && layout.controls.width >= 500 && layout.controls.height > layout.controls.width:
                .widePortrait
            case .compact where layout.controls.height > layout.controls.width:
                usesSystemToolbar && layout.controls.width < 500 ? .foldedPortrait : .portrait
            case .compact where layout.hasWideFlatSurface:
                .wideLandscape
            default:
                .adaptive
            }

            ZStack {
                HStack(alignment: .top, spacing: 0) {
                    if tablet {
                        tabletRemote(width: layout.controls.width, showsNativeKeyboard: showsNativeKeyboard)
                    } else if tabletopTyping {
                        tabletopKeyboardPane
                    } else {
                        remote(showHeader: !tabletop && !book, tabletop: tabletop, book: book, wide: wide,
                               compactHeight: tabletop || layout.usesTrailingShortcuts,
                               showsShortcuts: !usesSystemToolbar && !tabletop && !book && !layout.usesTrailingShortcuts,
                               phoneKeyboardLayout: phoneKeyboardLayout, showsNativeKeyboard: showsNativeKeyboard)
                        if !usesSystemToolbar && !tabletop && layout.usesTrailingShortcuts {
                            shortcutColumn
                        }
                    }
                }
                    // Recreate transient input when its hit targets move. The selected TV,
                    // navigation page, and mode live above this view.
                    .id(layout.arrangement)
                    .id(usesSystemToolbar)
                    .id([layout.controls.minX, layout.controls.minY, layout.controls.width, layout.controls.height])
                    .frame(width: layout.controls.width, height: layout.controls.height)
                    .position(x: layout.controls.midX, y: layout.controls.midY)

                if let companion = layout.companion {
                    Group {
                        if tabletop {
                            tabletopCompanion(groupsSideBySide: companion.width >= 430, keyboard: tabletopTyping)
                        } else {
                            bookCompanion
                                .clipped()
                        }
                    }
                    .id([companion.minX, companion.minY, companion.width, companion.height])
                    .frame(width: companion.width, height: companion.height)
                    .position(x: companion.midX, y: companion.midY)
                }
            }
            // The keyboard changes the available height. Keep its responder outside the layout's identity.
            .background(alignment: .topLeading) {
                if showsNativeKeyboard { nativeKeyboardInput }
            }
            .preference(key: RemotePaneControlsKey.self, value: book || tabletop || tablet)
            .onChange(of: layout.controls) { _, _ in heldHardwareKeys.removeAll() }
            .onChange(of: layout.arrangement) { _, _ in heldHardwareKeys.removeAll() }
            .onChange(of: usesSystemToolbar) { _, _ in heldHardwareKeys.removeAll() }
            .onChange(of: tabletRemoteOnRight) { _, _ in heldHardwareKeys.removeAll() }
        }
    }

    private func windowLayout(in geometry: GeometryProxy) -> RemoteWindowLayout {
        #if DEBUG
        if DemoMode.showsShortTabletop && geometry.size.height > geometry.size.width {
            // The fixture reserves a 34-point hinge and leaves a 160-point controls pane.
            let division = CGRect(x: 0, y: geometry.size.height - 200, width: geometry.size.width, height: 34)
            return RemoteWindowLayout(size: geometry.size, division: division)
        }
        #endif
        // Xcode 27.0 has Swift 6.4, but reserved regions arrived in iOS 27.1.
        #if compiler(>=6.4) && !IPHONE_SDK_27_0
        if #available(iOS 27.1, *) {
            return geometry.duoWindowLayout(bookRemoteOnRight: bookRemoteOnRight)
        }
        #endif
        return RemoteWindowLayout(size: geometry.size, division: nil)
    }

    private var bookCompanion: some View {
        VStack(spacing: 0) {
            switch bookPage.wrappedValue {
            case .remote:
                bookControls
            case .watch:
                WatchScreen(openApps: { bookPage.wrappedValue.showApps() })
            case let .apps(returnToWatch):
                BookAppsPane { bookPage.wrappedValue = returnToWatch ? .watch : .remote }
            }
            PageSwitcher(page: Binding {
                if case .remote = bookPage.wrappedValue { return 0 }
                return 1
            } set: { page in
                bookPage.wrappedValue = page == 0 ? .remote : .watch
            })
        }
    }

    private var bookControls: some View {
        ScrollView {
            VStack(spacing: 16) {
                remoteHeader(showTV: true, showsShortcuts: false)
                if !usesSystemToolbar {
                    let openApps = { bookPage.wrappedValue.showApps() }
                    ViewThatFits(in: .horizontal) {
                        TopBar(showsTVSelection: false, openApps: openApps)
                            .fixedSize(horizontal: true, vertical: false)
                        TopBar(showsTVSelection: false, vertical: true, openApps: openApps)
                    }
                }
                TVControls()
                swapSidesButton(remoteOnRight: $bookRemoteOnRight, identifier: "bookSwapSides")
            }
            .frame(maxWidth: 300)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func tabletRemote(width: CGFloat, showsNativeKeyboard: Bool) -> some View {
        // The system keyboard changes the available height. Keep header and navigation sizing stable.
        let scale = min(1.32, max(1, width / 640))
        return VStack(spacing: 12) {
            if width < 380 {
                TVSelectionButton().frame(minHeight: 44)
                TopBar(showsTVSelection: false, showsTVControls: model.current != nil)
                    .environment(\.remoteControlScale, 44.0 / 48.0)
            } else {
                TopBar(showsTVControls: model.current != nil)
            }
            StatusBanner()
            switch model.remoteControlMode {
            case .eyesFree:
                JoystickScreen(compactHeight: true, adaptiveBackBar: true, pageIsActive: pageIsActive)
            case .cursor:
                CursorScreen(wide: true, adaptiveBackBar: true, scrollStripOnLeading: tabletPadOnLeading,
                             swapSides: { tabletRemoteOnRight.toggle() }, pageIsActive: pageIsActive)
            case .standard, .keypad, .keyboard:
                RemoteModeLayout {
                    navRow
                } controls: {
                    tabletPadContent(showsNativeKeyboard: showsNativeKeyboard)
                        .id(tabletRemoteOnRight)
                }
            }
        }
        .padding(.horizontal, width >= 760 ? 24 : 20)
        .padding(.top, 8)
        .environment(\.remoteControlScale, scale)
        .environment(\.adaptiveKeyboardLayout, true)
        .overlay(alignment: .bottomTrailing) { inputLog }
    }

    private func tabletPadContent(showsNativeKeyboard: Bool) -> some View {
        GeometryReader { viewport in
            let twoColumns = viewport.size.width >= 640 && !dynamicTypeSize.isAccessibilitySize &&
                (viewport.size.width > viewport.size.height || showsNativeKeyboard)
            if mode == .keyboard && !showsNativeKeyboard {
                let companionWidth = min(284, viewport.size.width * 0.32,
                                         viewport.size.width - tabletColumnSpacing - KeyboardPadView.minimumTabletKeyGridWidth)
                if twoColumns && companionWidth >= TabletKeyboardNavigation.minimumPadSize + 16 {
                    tabletColumns(companionWidth: companionWidth, primary: {
                        tabletBufferedKeyboard(stacked: false)
                    }, companion: {
                        let padSize = min(224, companionWidth - 16, max(TabletKeyboardNavigation.minimumPadSize,
                                                                          viewport.size.height - 112))
                        TabletKeyboardNavigation(padSize: padSize)
                    })
                } else {
                    tabletBufferedKeyboard(stacked: true)
                        .frame(maxWidth: 960)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if twoColumns && model.current != nil {
                let companionWidth = min(420, viewport.size.width * 0.35)
                let primaryWidth = viewport.size.width - companionWidth - tabletColumnSpacing
                let padSize = min(420, primaryWidth - 16, max(156, viewport.size.height - 16))
                // Leave room below the grid for Swap Sides and the panel insets.
                let gridKeyHeight = TVControls.gridKeyHeight(width: companionWidth - 16,
                                                             height: viewport.size.height - 82)
                let showsFullControls = gridKeyHeight != nil
                let showsVolumeTitle = viewport.size.height >= 104
                let volumeKeyHeight = min(64, max(44, viewport.size.height - (showsVolumeTitle ? 32 : 8)))
                tabletColumns(companionWidth: companionWidth, showsSwap: showsFullControls, primary: {
                    if showsNativeKeyboard {
                        nativeKeyboardControls(maximumPadSize: min(320, padSize))
                    } else {
                        ScrollView {
                            pad.frame(width: padSize, height: padSize)
                                .padding(8)
                                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }, companion: {
                    TVControls(content: showsFullControls ? .all : .volume, showsSectionTitles: showsVolumeTitle)
                        .environment(\.remoteControlScale, (gridKeyHeight ?? volumeKeyHeight) / 48)
                })
            } else if showsNativeKeyboard {
                VStack(spacing: 12) {
                    nativeKeyboardControls(maximumPadSize: 300)
                    if viewport.size.height >= 300 {
                        TVControls(content: .volume)
                            .frame(maxWidth: 410)
                            .padding(.bottom, 8)
                    }
                }
            } else {
                let padSize = min(410, max(0, viewport.size.width - 16),
                                  max(156, viewport.size.height * 0.62))
                let gridWidth = min(520, max(0, viewport.size.width - 16))
                let gridKeyHeight = dynamicTypeSize.isAccessibilitySize ? nil
                    : TVControls.gridKeyHeight(width: gridWidth, height: viewport.size.height - padSize - 36)
                let volumeColumnWidth: CGFloat = 48
                let padSideInset = volumeColumnWidth + 12
                let showsVolumeColumn = gridKeyHeight == nil && mode == .dpad && !dynamicTypeSize.isAccessibilitySize
                    && viewport.size.width >= 160 + 2 * padSideInset
                    && viewport.size.height >= TVControls.volumeColumnHeight && model.current != nil
                    && [.volumeUp, .volumeDown, .mute].contains(where: { model.supports($0) })
                if showsVolumeColumn {
                    DPadView()
                        .frame(maxWidth: 410, maxHeight: 410)
                        .padding(.vertical, 8)
                        .padding(.horizontal, padSideInset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: tabletPadOnLeading ? .trailing : .leading) {
                            TVControls(content: .volumeColumn)
                                .frame(width: volumeColumnWidth)
                        }
                } else {
                    tabletStackedPad(padSize: padSize, gridWidth: gridWidth, gridKeyHeight: gridKeyHeight,
                                     height: viewport.size.height)
                }
            }
        }
    }

    private func tabletStackedPad(padSize: CGFloat, gridWidth: CGFloat, gridKeyHeight: CGFloat?, height: CGFloat) -> some View {
        VStack(spacing: 12) {
            if gridKeyHeight == nil && mode == .dpad {
                // The volume row takes its intrinsic height and the pad uses the remaining space.
                DPadView()
                    .padding(8)
                    .frame(maxWidth: padSize + 16, maxHeight: padSize + 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 20) {
                        pad.frame(width: padSize, height: padSize)
                        if let gridKeyHeight {
                            TVControls()
                                .frame(maxWidth: gridWidth)
                                .environment(\.remoteControlScale, gridKeyHeight / 48)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity, minHeight: gridKeyHeight != nil ? nil : height * 0.60)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            if gridKeyHeight == nil {
                TVControls(content: .volume)
                    .frame(maxWidth: 410)
                    .padding(.bottom, 8)
            }
        }
    }

    private func tabletColumns<Primary: View, Companion: View>(companionWidth: CGFloat, showsSwap: Bool = true,
                                                                 @ViewBuilder primary: () -> Primary,
                                                                 @ViewBuilder companion: () -> Companion) -> some View {
        let companionContent = companion()
        return HStack(spacing: tabletColumnSpacing) {
            primary()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.layoutDirection, layoutDirection)
                .accessibilitySortPriority(1)
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 12) {
                        companionContent
                        if showsSwap {
                            swapSidesButton(remoteOnRight: $tabletRemoteOnRight, identifier: "ipadSwapSides")
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, showsSwap ? 8 : 2)
                    .frame(minHeight: viewport.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: companionWidth)
            .environment(\.layoutDirection, layoutDirection)
        }
        // The stored side is physical, including in right-to-left languages.
        .environment(\.layoutDirection, tabletRemoteOnRight ? .rightToLeft : .leftToRight)
    }

    private var tabletPadOnLeading: Bool {
        tabletRemoteOnRight != (layoutDirection == .leftToRight)
    }

    private func swapSidesButton(remoteOnRight: Binding<Bool>, identifier: String) -> some View {
        Button {
            Haptics.tap()
            remoteOnRight.wrappedValue.toggle()
        } label: {
            Label("Swap Sides", systemImage: "arrow.left.arrow.right")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .accessibilityHint(remoteOnRight.wrappedValue ? "Move the main remote to the left" : "Move the main remote to the right")
        .accessibilityIdentifier(identifier)
    }

    private func tabletopCompanion(groupsSideBySide: Bool, keyboard: Bool) -> some View {
        Group {
            if keyboard {
                GeometryReader { geometry in
                    ScrollView {
                        VStack(spacing: 8) {
                            tabletopTVStatus(prominent: false)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                    tabletopKeyboardHeaderHeight = $0
                                }
                            tabletopKeyboardControls(in: geometry.size)
                        }
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .bottom)
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                VStack(spacing: 0) {
                    GeometryReader { geometry in
                        ScrollView {
                            tabletopTVStatus(prominent: true)
                                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    // Keep media keys next to the hinge when status appears, wraps, or scrolls.
                    tabletopMedia(groupsSideBySide: groupsSideBySide)
                }
            }
        }
        .accessibilityIdentifier("remoteTVStatusPane")
    }

    private func tabletopKeyboardControls(in viewport: CGSize) -> some View {
        #if DEBUG
        let width = min(viewport.width, DemoMode.shortTabletopCompanionWidth ?? .infinity)
        #else
        let width = viewport.width
        #endif
        let mediaWidth: CGFloat = 166
        let minimumGap: CGFloat = 24
        let compactSize: CGFloat = 156
        let controlsWidth = min(440, max(0, width - 40))
        // Keep the TV picker and Clear visible when the upper pane has room for them.
        let heightForPad = viewport.height - tabletopKeyboardHeaderHeight - 68
        let sideBySideSize = max(compactSize, min(210, controlsWidth - mediaWidth - minimumGap, heightForPad))
        let stackedSize = min(210, controlsWidth, max(compactSize, heightForPad - (model.current == nil ? 0 : 128)))
        return VStack(spacing: 12) {
            if model.current != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        TVControls(content: .media)
                            .frame(width: mediaWidth)
                            .environment(\.layoutDirection, layoutDirection)
                        Spacer(minLength: minimumGap)
                            .frame(maxWidth: 64)
                        tabletopDirectionPad(size: sideBySideSize)
                            .environment(\.layoutDirection, layoutDirection)
                    }
                    // Keep the D-pad on the physical right in every language.
                    .environment(\.layoutDirection, .leftToRight)
                    VStack(spacing: 12) {
                        TVControls(content: .media)
                        tabletopDirectionPad(size: stackedSize)
                    }
                }
            } else {
                tabletopDirectionPad(size: stackedSize)
            }
        }
        .frame(maxWidth: controlsWidth)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func tabletopDirectionPad(size: CGFloat) -> some View {
        VStack(spacing: 8) {
            DPadView().frame(width: size, height: size)
            KeyboardClearButton().frame(width: 64, height: 44)
        }
    }

    private func tabletopTVStatus(prominent: Bool) -> some View {
        VStack(spacing: 12) {
            TVSelectionButton(prominent: prominent)
                .accessibilityIdentifier("tabletopTVSelection")
            if let appName = model.lastReportedAppName {
                Label("Last reported app · \(appName)", systemImage: "play.tv")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .accessibilityLabel("Last reported app, \(appName)")
                    .accessibilityIdentifier("tabletopForegroundApp")
            }
            StatusBanner()
            if !usesSystemToolbar {
                TopBar(showsTVSelection: false)
            }
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder private func tabletopMedia(groupsSideBySide: Bool) -> some View {
        if model.current != nil {
            TVControls(content: .media, groupsSideBySide: groupsSideBySide)
                .frame(maxWidth: 440)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
    }

    private var tabletopKeyboardPane: some View {
        RemoteModeLayout {
            navRow
        } controls: {
            GeometryReader { viewport in
                Group {
                    if viewport.size.height >= KeyboardPadView.minimumPhoneKeyGridHeight {
                        KeyboardPadView(layout: .phoneKeys)
                            .environment(\.adaptiveKeyboardLayout, true)
                    } else {
                        KeyboardSheetButton().accessibilityIdentifier("tabletopKeyboardSheet")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .overlay(alignment: .bottomTrailing) { inputLog }
    }

    private var shortcutColumn: some View {
        ScrollView {
            VStack(spacing: 12) {
                TopBar(showsTVSelection: false, vertical: true)
                if model.current != nil && model.remoteControlMode.isGestureMode &&
                    (model.supports(.volumeUp) || model.supports(.volumeDown)) {
                    volume.frame(height: 124)
                }
            }
            .padding(.vertical, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(width: 50)
        .padding(.trailing, 12)
    }
    #endif

    private func remote(showHeader: Bool, tabletop: Bool, book: Bool = false, wide: Bool = false, compactHeight: Bool = false,
                        showsShortcuts: Bool = true, phoneKeyboardLayout: KeyboardPadView.PhoneLayout = .adaptive,
                        showsNativeKeyboard: Bool = false) -> some View {
        #if os(iOS)
        let phoneKeyboard = mode == .keyboard
        let inlineTVSelection = phoneKeyboard && compactHeight && !tabletop
        #else
        let phoneKeyboard = false
        let inlineTVSelection = false
        #endif
        let fullWidthKeyboard = phoneKeyboard && phoneKeyboardLayout == .wideLandscape
        return VStack(spacing: compactHeight ? 6 : 12) {
            if !inlineTVSelection {
                remoteHeader(showTV: showHeader, showsShortcuts: showsShortcuts)
            }
            switch model.remoteControlMode {
            case .keyboard where phoneKeyboard:
                RemoteModeLayout(spacing: compactHeight ? 8 : 12) {
                    if inlineTVSelection {
                        HStack(spacing: 12) {
                            TVSelectionButton()
                                .frame(width: 144)
                                .frame(minHeight: 44)
                            navRow
                        }
                        StatusBanner()
                    } else {
                        navRow
                    }
                } controls: {
                    #if os(iOS)
                    if showsNativeKeyboard {
                        nativeKeyboardControls()
                    } else {
                        KeyboardPadView(layout: .phone(phoneKeyboardLayout))
                            .frame(maxWidth: compactHeight || fullWidthKeyboard ? .infinity : 440)
                            .padding(.bottom, 6)
                    }
                    #else
                    KeyboardPadView(layout: .phone(phoneKeyboardLayout))
                        .frame(maxWidth: compactHeight || fullWidthKeyboard ? .infinity : 440)
                        .padding(.bottom, 6)
                    #endif
                }
            case .standard, .keyboard, .keypad:
                standardMode(compactHeight: compactHeight, tabletop: tabletop, book: book, wide: wide)
            case .eyesFree:
                JoystickScreen(compactHeight: compactHeight, pageIsActive: pageIsActive)
            case .cursor:
                CursorScreen(compactHeight: compactHeight, wide: wide, surfaceOnly: tabletop, tabletop: tabletop,
                             pageIsActive: pageIsActive)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(maxWidth: wide || compactHeight || fullWidthKeyboard ? .infinity : 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.adaptiveKeyboardLayout, book || tabletop || wide || phoneKeyboard)
        .overlay(alignment: .bottomTrailing) { inputLog }
    }

    @ViewBuilder private func remoteHeader(showTV: Bool, showsShortcuts: Bool) -> some View {
        if showsShortcuts {
            TopBar(showsTVSelection: showTV)
        } else if showTV {
            TVSelectionButton().frame(minHeight: 40)
        }
        if showTV { StatusBanner() }
    }

    @ViewBuilder private var inputLog: some View {
        #if DEBUG
        if DemoMode.isEnabled, model.remoteControlMode != .eyesFree,
           UserDefaults.standard.bool(forKey: "demoInputLog") {
            Text("\(model.demoInputCount):\(model.demoLastInput)")
                .font(.caption.monospaced())
                .accessibilityIdentifier("demoPadInputLog")
                .allowsHitTesting(false)
        }
        #endif
    }

    private func standardMode(compactHeight: Bool, tabletop: Bool, book: Bool, wide: Bool) -> some View {
        let usesCompactPad = compactHeight && mode != .keyboard
        return RemoteModeLayout {
            HStack(spacing: 8) {
                navRow
                if book && model.current != nil {
                    switch bookPage.wrappedValue {
                    case .remote:
                        EmptyView()
                    case .watch, .apps:
                        TVControlsButton(prefersPopover: true)
                    }
                }
            }
        } controls: {
            if wide && mode == .dpad {
                wideDirectionalControls
            } else if usesCompactPad {
                ScrollView {
                    HStack(alignment: .top, spacing: 16) {
                        pad.frame(height: 192)
                        if !book {
                            TVControls(content: tabletop ? .navigation : .all)
                        }
                    }
                    .padding(.horizontal, 5)
                    .padding(.bottom, 12)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                standardControls(book: book, wide: wide)
            }
        }
    }

    private func tabletBufferedKeyboard(stacked: Bool) -> some View {
        GeometryReader { viewport in
            #if DEBUG
            let width = min(viewport.size.width, DemoMode.keyboardTestWidth ?? .infinity)
            #else
            let width = viewport.size.width
            #endif
            let controlsSpacing: CGFloat = stacked ? 20 : 12
            let minimumPadSize = TabletKeyboardNavigation.minimumPadSize
            let typingAreaOffset = stacked ? minimumPadSize + TabletKeyboardNavigation.editingHeight + controlsSpacing : 0
            let padLimit = min(272, max(minimumPadSize, width * 0.33))
            let rowCount: CGFloat = width >= KeyboardPadView.minimumTabletKeyGridWidth ? 5 : 4
            let rowSpacing = (rowCount - 1) * 9
            let minimumHeight = typingAreaOffset + rowCount * 44 + rowSpacing
            let maximumHeight = typingAreaOffset + rowCount * 64 + rowSpacing + (stacked ? padLimit - minimumPadSize : 0)
            let spareHeight = max(0, viewport.size.height - typingAreaOffset - rowCount * 56 - rowSpacing)
            let padSize = min(padLimit, minimumPadSize + spareHeight)
            ScrollView {
                KeyboardPadView(layout: stacked ? .stackedTablet(controlsSpacing: controlsSpacing, padSize: padSize) : .tabletKeys)
                    .frame(height: min(maximumHeight, max(minimumHeight, viewport.size.height)))
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: maximumHeight)
            .frame(width: width)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: stacked ? .bottom : .center)
        }
    }

    private var wideDirectionalControls: some View {
        GeometryReader { geo in
            let size = min(380, max(170, geo.size.height - 24), geo.size.width * 0.55)
            ScrollView {
                HStack(spacing: 24) {
                    DPadView().frame(width: size, height: size)
                    TVControls().frame(maxWidth: 340)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func standardControls(book: Bool, wide: Bool) -> some View {
        GeometryReader { geo in
            let spacing: CGFloat = geo.size.height < 620 ? 10 : 18
            let controlsHeight: CGFloat = book ? 0 : 184
            let padHeight = mode == .keyboard ? max(300, geo.size.height - 28)
                : min(340, max(170, geo.size.height - controlsHeight - spacing - 28))
            ScrollView {
                VStack(spacing: spacing) {
                    pad.frame(height: padHeight)
                        .padding(.vertical, 4)
                    if mode != .keyboard && !book {
                        TVControls()
                    }
                }
                .padding(.bottom, 20)
                .frame(maxWidth: wide ? geo.size.width * 0.88 : 440)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var navRow: some View {
        RemoteNavigationRow(selection: Binding(get: { model.remoteControlMode }, set: model.selectRemoteMode),
                            modes: model.availableRemoteModes, enabled: model.remoteCommandsAvailable,
                            back: { sendNavigation(.back) }, home: { sendNavigation(.home) })
    }

    private func sendNavigation(_ key: RemoteKey) {
        guard model.supports(key) else { return }
        Haptics.tap()
        model.press(key)
    }

    @ViewBuilder private var pad: some View {
        switch mode {
        case .dpad: DPadView()
        case .keyboard: KeyboardPadView()
        case .keypad: KeypadView()
        }
    }

    private var volume: some View {
        Rocker(label: "VOL", up: .volumeUp, down: .volumeDown, upSymbol: "plus", downSymbol: "minus")
    }

    private func handleHardwareKey(_ press: KeyPress) -> KeyPress.Result {
        let character = press.key.character
        if press.phase == .up {
            heldHardwareKeys.remove(character)
            return .ignored
        }
        if press.phase == .repeat, !heldHardwareKeys.contains(character) { return .ignored }
        let result = handleKey(press)
        if press.phase == .down, result == .handled { heldHardwareKeys.insert(character) }
        return result
    }

    /// Hardware keyboard control.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard model.remoteCommandsAvailable else { return .ignored }
        if mode == .keyboard, let result = typeKey(press) { return result }
        let key: RemoteKey? = switch press.key {
        case .upArrow: .up
        case .downArrow: .down
        case .leftArrow: .left
        case .rightArrow: .right
        case .return: .select
        case .escape, .delete: .back
        case .space: .playPause
        default:
            switch press.characters.lowercased() {
            case "h": .home
            case "m": .mute
            case "=", "+": .volumeUp
            case "-", "_": .volumeDown
            case "]": .channelUp
            case "[": .channelDown
            case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9": .digit(Int(press.characters)!)
            default: nil
            }
        }
        if press.characters == "k" {
            model.showKeyboard()
            return .handled
        }
        guard let key else { return .ignored }
        model.press(key)
        return .handled
    }

    /// With the keyboard pad showing, typing goes to the TV instead of triggering shortcuts.
    private func typeKey(_ press: KeyPress) -> KeyPress.Result? {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return nil }
        switch press.key {
        case .return:
            model.typeReturn()
        case .delete:
            model.typeDelete()
        case .upArrow, .downArrow, .leftArrow, .rightArrow, .escape:
            return nil
        default:
            guard let c = press.characters.first, press.characters.count == 1, !c.isNewline,
                  c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
            model.type(press.characters)
        }
        return .handled
    }
}

#if os(iOS)
struct RemotePaneControlsKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
#endif

private struct TVControlsButton: View {
    @Environment(\.remoteControlScale) private var controlScale
    @State private var showingControls = false
    var prefersPopover = false

    var body: some View {
        KeyCap(shape: Circle(), accessibilityLabel: "TV Controls") {
            showingControls = true
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 16 * controlScale, weight: .semibold))
        }
        .frame(width: 48 * controlScale, height: 48 * controlScale)
        .popover(isPresented: $showingControls) {
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Text("TV Controls").font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button {
                            showingControls = false
                        } label: {
                            Image(systemName: "xmark")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close TV Controls")
                    }
                    TVControls()
                }
                .foregroundStyle(Theme.label)
                .padding(20)
                .frame(maxWidth: 360)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(idealWidth: 340, idealHeight: 420)
            #if os(iOS)
            .presentationCompactAdaptation(prefersPopover ? .popover : .automatic)
            #endif
        }
    }
}

private struct TVControls: View {
    enum Content { case all, navigation, media, volume, volumeColumn }

    private static let gridSpacing: CGFloat = 10
    private static let volumeColumnSpacing: CGFloat = 8
    private static let volumeColumnKeyHeight: CGFloat = 44
    static let volumeColumnHeight = 3 * volumeColumnKeyHeight + 2 * volumeColumnSpacing

    static func gridKeyHeight(width: CGFloat, height: CGFloat) -> CGFloat? {
        let columnWidth = (width - 3 * gridSpacing) / 4
        let availableRowHeight = (height - 2 * gridSpacing) / 3
        guard min(columnWidth, availableRowHeight) >= 44 else { return nil }
        return min(76, max(44, columnWidth * 0.88), availableRowHeight)
    }

    private struct Control {
        let key: RemoteKey
        let symbol: String
        var repeats = false
    }

    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var controlScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var content: Content = .all
    var groupsSideBySide = false
    var showsSectionTitles = true

    private let menu = Control(key: .menu, symbol: "line.3.horizontal")
    private let input = Control(key: .input, symbol: "rectangle.portrait.and.arrow.right")
    private let info = Control(key: .info, symbol: "info.circle")
    private let search = Control(key: .search, symbol: "magnifyingglass")
    private let mute = Control(key: .mute, symbol: "speaker.slash.fill")
    private let channel: [Control] = [
        .init(key: .channelUp, symbol: "chevron.up", repeats: true),
        .init(key: .channelDown, symbol: "chevron.down", repeats: true),
    ]
    private let volumeDown = Control(key: .volumeDown, symbol: "speaker.minus", repeats: true)
    private let volumeUp = Control(key: .volumeUp, symbol: "speaker.plus", repeats: true)
    private var volume: [Control] { [volumeDown, mute, volumeUp] }
    private let playback: [Control] = [
        .init(key: .rewind, symbol: "backward.fill", repeats: true), .init(key: .playPause, symbol: "playpause.fill"),
        .init(key: .fastForward, symbol: "forward.fill", repeats: true),
    ]

    var body: some View {
        if let device = model.current {
            Group {
                if content == .volumeColumn {
                    VStack(spacing: Self.volumeColumnSpacing) {
                        buttons(supported([volumeUp, volumeDown, mute]), height: Self.volumeColumnKeyHeight)
                    }
                } else if (content == .all || content == .navigation) && !dynamicTypeSize.isAccessibilitySize {
                    ViewThatFits(in: .horizontal) {
                        remoteGrid
                        groupedControls
                    }
                } else {
                    groupedControls
                }
            }
            .id(device.id)
            // A mode change ends any press held on the shared controls.
            .id(model.remoteControlMode)
            .disabled(!model.remoteCommandsAvailable)
        }
    }

    private var remoteGrid: some View {
        let gap = Self.gridSpacing
        let showsChannel = model.supports(.channelUp) || model.supports(.channelDown)
        let showsVolume = content == .all && (model.supports(.volumeUp) || model.supports(.volumeDown))
        let bottomKeys = content == .all ? supported(playback + [mute]) : []
        return VStack(spacing: gap) {
            if !supported([menu, input, info, search]).isEmpty || showsChannel || showsVolume {
                HStack(spacing: gap) {
                    utilityColumn([menu, info], spacing: gap)
                    utilityColumn([input, search], spacing: gap)
                    if showsChannel {
                        Rocker(label: "CH", up: .channelUp, down: .channelDown, upSymbol: "chevron.up", downSymbol: "chevron.down")
                            .frame(minWidth: 44, maxWidth: .infinity)
                    }
                    if showsVolume {
                        Rocker(label: "VOL", up: .volumeUp, down: .volumeDown, upSymbol: "plus", downSymbol: "minus")
                            .frame(minWidth: 44, maxWidth: .infinity)
                    }
                }
                .frame(height: 96 * controlScale + gap)
            }
            if !bottomKeys.isEmpty {
                HStack(spacing: gap) { buttons(bottomKeys) }
            }
        }
    }

    @ViewBuilder private func utilityColumn(_ keys: [Control], spacing: CGFloat) -> some View {
        let keys = supported(keys)
        if !keys.isEmpty {
            VStack(spacing: spacing) { buttons(keys) }
                .frame(minWidth: 44, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var groupedControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if content == .all || content == .navigation {
                pairedGroups {
                    group("TV", keys: [menu, input, info, search])
                    group("Channel", keys: channel)
                }
            }
            if content == .all || content == .media {
                pairedGroups {
                    group("Volume", keys: volume)
                    group("Playback", keys: playback)
                }
            }
            if content == .volume { group("Volume", keys: volume) }
        }
    }

    private func supported(_ keys: [Control]) -> [Control] {
        keys.filter { model.supports($0.key) }
    }

    @ViewBuilder private func pairedGroups<Groups: View>(@ViewBuilder groups: () -> Groups) -> some View {
        if groupsSideBySide && !dynamicTypeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12, content: groups)
                VStack(alignment: .leading, spacing: 12, content: groups)
            }
        } else {
            VStack(alignment: .leading, spacing: 12, content: groups)
        }
    }

    @ViewBuilder private func group(_ title: String, keys: [Control]) -> some View {
        let supportedKeys = supported(keys)
        if !supportedKeys.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if showsSectionTitles {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
                        .accessibilityAddTraits(.isHeader)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        buttons(supportedKeys)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 8), count: 2), spacing: 8) {
                        buttons(supportedKeys)
                    }
                }
            }
        }
    }

    private func buttons(_ controls: [Control], height: CGFloat? = nil) -> some View {
        ForEach(controls, id: \.key) { item in
            RemoteKeyButton(key: item.key, symbol: item.symbol, repeats: item.repeats,
                            label: item.key == .input && model.current?.brand == .roku ? "TV Tuner" : nil)
                .frame(minWidth: 44)
                .frame(height: height ?? 48 * controlScale)
        }
    }
}

// MARK: - Top bar

private struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var controlScale
    var showsTVSelection = true
    var vertical = false
    var showsTVControls = false
    var openApps: (() -> Void)?

    var body: some View {
        let buttonSize = 48 * controlScale
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            RemotePowerButton().frame(width: buttonSize, height: buttonSize)

            if showsTVSelection {
                TVSelectionButton()
            } else if !vertical {
                Spacer(minLength: 0)
            }

            KeyCap(shape: Circle(), accessibilityLabel: "Keyboard") {
                model.showKeyboard()
            } label: {
                Image(systemName: "keyboard").font(.system(size: 16 * controlScale, weight: .semibold))
            }
            .frame(width: buttonSize, height: buttonSize)
            .accessibilityIdentifier("remoteKeyboardShortcut")

            #if os(iOS)
            if model.current != nil {
                KeyCap(shape: Circle(), accessibilityLabel: "TV Apps") {
                    if let openApps { openApps() }
                    else { model.showingApps = true }
                } label: {
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 16 * controlScale, weight: .semibold))
                }
                .frame(width: buttonSize, height: buttonSize)
            }
            #endif
            SettingsButton(diameter: buttonSize)
            if showsTVControls { TVControlsButton() }
        }
    }
}

struct RemotePowerButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var controlScale

    var body: some View {
        // Samsung TVs can use a separate full power-off command.
        KeyCap(shape: Circle(), tint: Theme.power, accessibilityLabel: "Power",
               holdAction: model.supports(.powerOff) ? { model.press(.powerOff) } : nil,
               holdName: "Turn off TV") {
            model.press(.power)
        } label: {
            Image(systemName: "power").font(.system(size: 18 * controlScale, weight: .bold)).foregroundStyle(Theme.power)
        }
    }
}

private struct TVSelectionButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var controlScale
    var prominent = false

    var body: some View {
        Button { model.showingDevices = true } label: {
            VStack(spacing: 3) {
                if prominent {
                    Image(systemName: "tv")
                        .font(.largeTitle)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                        .padding(.bottom, 8)
                }
                HStack(spacing: 5) {
                    Text(model.current?.name ?? "Choose a TV")
                        .font(prominent ? .title2.weight(.semibold) : .system(size: 17 * controlScale, weight: .semibold, design: .rounded))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.secondary)
                }
                StatusLine(prominent: prominent)
            }
            .foregroundStyle(Theme.label)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose which TV to control")
    }
}

private struct StatusLine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var controlScale
    var prominent = false

    var body: some View {
        let (text, color): (String, Color) = switch model.state {
        case .connected: ("Connected", Theme.accent)
        case .connecting: ("Connecting…", .yellow)
        case .pairing: ("Pairing…", .yellow)
        case .unpaired: ("Not paired yet", .orange)
        case .failed: ("Not connected", Theme.power)
        case .idle: (model.current == nil ? "No TV selected" : "Ready", Theme.secondary)
        }
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(prominent ? .headline : .system(size: 12 * controlScale, weight: .medium)).foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: - Status banner

private struct StatusBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.current == nil {
            card(symbol: "sparkle.magnifyingglass", title: "Let's find your TV",
                 message: "Just a TV Remote works with Google TV, Android TV, Roku, Samsung and LG TVs on your Wi-Fi.",
                 action: "Find TVs") { model.showingDevices = true }
        } else if let device = model.current {
            switch model.state {
            case .unpaired:
                card(symbol: "link", title: "Pair with \(device.name)",
                     message: device.brand.pairingExplanation, action: "Pair") { model.startPairing() }
            case .failed where model.isRelocating:
                card(symbol: "dot.radiowaves.left.and.right", title: "Looking for \(device.name)…",
                     message: "It may have moved to a new address on your network.", action: nil) {}
            case .failed(let message):
                card(symbol: "wifi.exclamationmark", title: "Can't reach \(device.name)",
                     message: message, action: "Try again") { model.reconnect() }
            default:
                EmptyView()
            }
        }
    }

    private func card(symbol: String, title: String, message: String, action: String?, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(Theme.label)
                Text(message).font(.system(size: 13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                if let action {
                    Button(action: perform) {
                        Text(action)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Capsule().fill(Theme.accent))
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                } else {
                    ProgressView().controlSize(.small).padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.well))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.accent.opacity(0.25), lineWidth: 1))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

// MARK: - Pieces

private struct Rocker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var controlScale
    let label: String
    let up: RemoteKey
    let down: RemoteKey
    let upSymbol: String
    let downSymbol: String

    var body: some View {
        if model.supports(up) && model.supports(down) {
            pair
        } else if model.supports(up) {
            RemoteKeyButton(key: up, symbol: up == .volumeUp ? "speaker.plus" : upSymbol, repeats: true)
        } else if model.supports(down) {
            RemoteKeyButton(key: down, symbol: down == .volumeDown ? "speaker.minus" : downSymbol, repeats: true)
        }
    }

    private var pair: some View {
        VStack(spacing: 2) {
            KeyCap(shape: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 6, bottomTrailingRadius: 6, topTrailingRadius: 22, style: .continuous),
                   accessibilityLabel: up.accessibilityName,
                   repeatAction: model.repeatAction(for: up)) {
                model.press(up)
            } label: {
                Image(systemName: upSymbol).font(.system(size: 19 * controlScale, weight: .bold)).padding(.bottom, 10)
            }
            KeyCap(shape: UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 22, bottomTrailingRadius: 22, topTrailingRadius: 6, style: .continuous),
                   accessibilityLabel: down.accessibilityName,
                   repeatAction: model.repeatAction(for: down)) {
                model.press(down)
            } label: {
                Image(systemName: downSymbol).font(.system(size: 19 * controlScale, weight: .bold)).padding(.top, 10)
            }
        }
        .overlay {
            Text(label)
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .tracking(1)
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Theme.background))
                .overlay(Capsule().strokeBorder(.white.opacity(0.06), lineWidth: 1))
                .allowsHitTesting(false)
        }
    }
}

struct AppTile: View {
    let app: TVApp
    let style: CatalogApp?
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack {
                if let style {
                    shape.fill(style.background)
                    if let iconName = style.iconName {
                        Image(iconName)
                            .renderingMode(.original)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 56, maxHeight: 28)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 14)
                            .accessibilityHidden(true)
                    } else {
                        Text(style.name)
                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                            .foregroundStyle(style.foreground)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 24)
                    }
                } else if let icon = app.iconURL {
                    shape.fill(Theme.keyTop).overlay {
                        AsyncImage(url: icon) { image in
                            image.resizable().scaledToFit().padding(8)
                        } placeholder: {
                            appName
                        }
                        .accessibilityHidden(true)
                    }
                } else {
                    KeySurface(shape: shape)
                    appName
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipShape(shape)
            .contentShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 1))
            .compositingGroup()
            .shadow(color: .black.opacity(0.45), radius: 6, y: 3)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Open \(app.name)")
    }

    private var appName: some View {
        Text(app.name)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.label)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 6)
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.18, dampingFraction: 0.65), value: configuration.isPressed)
    }
}
