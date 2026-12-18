import SwiftUI

#if os(iOS)
extension GeometryProxy {
    func remoteWindowLayout(bookRemoteOnRight: Bool = false) -> RemoteWindowLayout {
        #if DEBUG
        if DemoMode.showsShortTabletop && size.height > size.width {
            // Use the same simulated hinge for tab selection and keyboard layout on every SDK.
            let division = CGRect(x: 0, y: size.height - 200, width: size.width, height: 34)
            return RemoteWindowLayout(size: size, division: division)
        }
        #endif
        // Xcode 27.0 has Swift 6.4, but reserved regions arrived in iOS 27.1.
        #if compiler(>=6.4) && !IPHONE_SDK_27_0
        if #available(iOS 27.1, *) {
            return RemoteWindowLayout(size: size, division: reservedRegions(kind: .division).first?.frame,
                                      occlusions: reservedRegions(kind: .occlusion).map(\.frame),
                                      bookRemoteOnRight: bookRemoteOnRight)
        }
        #endif
        return RemoteWindowLayout(size: size, division: nil)
    }
}
#endif

struct RemoteScreen: View {
    @Environment(AppModel.self) private var model
    var usesSystemToolbar = false
    var foldedKeyboard = false
    var pageIsActive: () -> Bool = { true }
    var selectedTab: Binding<RemoteTab> = .constant(.remote)
    var showsBookApps: Binding<Bool> = .constant(false)
    var usesCompanion = false
    var browserExpansion: Binding<Bool>?
    var windowLayoutWithoutKeyboard: RemoteWindowLayout?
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
    // Layout follows this device and navigation style, independently of the selected TV.
    static let layoutKey: String = {
        #if DEBUG
        if DemoMode.isEnabled {
            let profile = UserDefaults.standard.string(forKey: "demoLayoutProfile") ?? "default"
            return "demo.\(profile).remote.fullWidth."
        }
        #endif
        return "remote.fullWidth."
    }()
    @AppStorage(layoutKey + "standard") private var fullWidthDPad = true
    @AppStorage(layoutKey + "eyesFree") private var fullWidthJoystick = true
    @AppStorage(layoutKey + "cursor") private var fullWidthCursor = true
    @State private var tabletShowsFullControls = false
    @State private var tabletopHeaderHeight: CGFloat = 64
    @State private var tabletopControlsHeight: CGFloat = 0
    @State private var tabletopNavigationPress: RemoteNavigationPress?
    @FocusState private var draftFocused: Bool
    @State private var draftSendFailed = false
    var showsTabletopWatchShortcut = false
    var toolActions: RemoteToolActions
    @Binding var hidesNativeKeyboard: Bool
    @State private var liveKeyboardInput = LiveKeyboardInput()
    @Environment(\.watchBrowser) private var watchBrowser
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    private let tabletColumnSpacing: CGFloat = 24
    private let tabletopNavigationInset: CGFloat = 20
    #endif

    var body: some View {
        let controlMode = model.remoteControlMode
        let deviceID = model.currentID
        Group {
            #if os(iOS)
            adaptiveRemote
            #else
            remote(showHeader: true)
            #endif
        }
        .environment(\.remoteRepeatIsCurrent, { requiresCurrentConnection in
            model.remoteControlMode == controlMode && model.currentID == deviceID && pageIsActive() &&
                model.remoteCommandsAvailable && allowsRemoteRepeat && (!requiresCurrentConnection || !model.isConnectionPaused)
        })
        .background(Theme.background.ignoresSafeArea())
        // Browsers and the remote share this focus container in landscape.
        // Keep it mounted during expansion. Hardware commands still check pageIsActive.
        .focusable(usesCompanion || pageIsActive())
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: [.down, .repeat, .up], action: handleHardwareKey)
        .onAppear {
            #if os(iOS)
            focused = pageIsActive() && mode != .keyboard
            #else
            focused = pageIsActive()
            #endif
        }
        .onDisappear {
            #if os(macOS)
            // The window shares its model with the next window, but its pad has no visible draft.
            model.typed = ""
            #else
            liveKeyboardInput.cancel()
            if model.typesLive { model.typed = "" }
            #endif
        }
        .onChange(of: mode) { oldMode, newMode in
            #if os(macOS)
            if oldMode == .keyboard { model.typed = "" }
            #else
            if oldMode == .keyboard {
                liveKeyboardInput.cancel()
                draftSendFailed = false
                focused = pageIsActive()
            } else if newMode == .keyboard {
                focused = false
            }
            #endif
        }
        .onChange(of: focused) { _, _ in heldHardwareKeys.removeAll() }
        .onChange(of: pageIsActive()) { _, active in
            heldHardwareKeys.removeAll()
            #if os(iOS)
            // Bringing back the remote beside an active search must not steal the insertion point.
            if selectedTab.wrappedValue == .watch, watchBrowser.wrappedValue.focusedSearch != nil { return }
            focused = active && mode != .keyboard
            #else
            focused = active
            #endif
        }
        #if os(iOS)
        .onChange(of: model.state) { _, state in
            if state == .connecting && usesBufferedTabletopKeyboard { heldHardwareKeys.removeAll() }
            if liveKeyboardInput.hasPending {
                liveKeyboardInput.flush(to: model, isActive: { keyboardNavigationIsActive })
            }
        }
        .onChange(of: model.keyboardInputMode) { _, _ in
            liveKeyboardInput.cancel()
            heldHardwareKeys.removeAll()
            draftSendFailed = false
            hidesNativeKeyboard = false
        }
        .onChange(of: model.keyboardDraft) { _, _ in
            liveKeyboardInput.discardPendingDraft()
            draftSendFailed = false
        }
        .onChange(of: model.currentID) { _, _ in
            liveKeyboardInput.cancel()
            draftSendFailed = false
        }
        .onChange(of: keyboardNavigationIsActive) { wasActive, active in
            if wasActive && !active { liveKeyboardInput.cancel() }
        }
        #endif
        .onChange(of: model.remoteCommandsAvailable) { _, _ in heldHardwareKeys.removeAll() }
    }

    private var allowsRemoteRepeat: Bool {
        #if os(iOS)
        !liveKeyboardInput.hasPending
        #else
        true
        #endif
    }

    #if os(iOS)
    // Navigation stays available with the software keyboard hidden or reconnecting.
    private var keyboardNavigationIsActive: Bool {
        mode == .keyboard && selectedTab.wrappedValue == .remote &&
            pageIsActive() && scenePhase == .active && model.remoteCommandsAvailable
    }

    private var nativeKeyboardIsActive: Bool {
        if case .pairing = model.state { return false }
        guard !model.typesLive || model.canSendKeyboardPadText else { return false }
        return mode == .keyboard && selectedTab.wrappedValue == .remote && pageIsActive() && scenePhase == .active &&
            UIApplication.shared.applicationState == .active &&
            model.remoteCommandsAvailable && !hidesNativeKeyboard
    }

    private func nativeKeyboardControls(maximumPadSize: CGFloat) -> some View {
        GeometryReader { geometry in
            let buttonWidth: CGFloat = foldedKeyboard ? 44 : 68
            let buttonSpacing: CGFloat = 8
            if geometry.size.height < 88 && geometry.size.width >= RemoteWindowLayout.keyboardRowWidth {
                keyboardButtonRow
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if geometry.size.height < 100 {
                let groupSpacing: CGFloat = 12
                let editingWidth = 2 * buttonWidth + buttonSpacing
                // The D-pad backing extends six points beyond the controls on each edge.
                let padSpace = geometry.size.width - editingWidth - groupSpacing
                let size = max(0, min(maximumPadSize, geometry.size.height - 12, padSpace - 12))
                HStack(spacing: groupSpacing) {
                    DPadView { sendNativeKeyboardControl(.press($0)) }
                        .frame(width: size, height: size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack(spacing: buttonSpacing) {
                        nativeKeyboardEditingButtons(width: buttonWidth, iconOnly: foldedKeyboard)
                    }
                }
            } else {
                // The pad backing extends six points on each side. On the folded
                // display the gap to the editing column includes its trailing edge.
                let gap: CGFloat = foldedKeyboard ? 12 : 16
                let inset: CGFloat = foldedKeyboard ? 6 : 12
                let size = max(0, min(maximumPadSize, geometry.size.height - 12,
                                      geometry.size.width - buttonWidth - gap - inset))
                HStack(spacing: gap) {
                    DPadView { sendNativeKeyboardControl(.press($0)) }
                        .frame(width: size, height: size)
                    VStack(spacing: buttonSpacing) {
                        nativeKeyboardEditingButtons(width: buttonWidth, iconOnly: foldedKeyboard)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: maximumPadSize + 112)
    }

    private var keyboardButtonRow: some View {
        HStack(spacing: 4) {
            nativeKeyboardDirectionButton(.left, symbol: "chevron.left", size: 44)
            nativeKeyboardDirectionButton(.up, symbol: "chevron.up", size: 44)
            KeyCap(shape: Circle(), accessibilityLabel: "OK") {
                sendNativeKeyboardControl(.press(.select))
            } label: {
                Text("OK").font(.system(size: 16, weight: .bold, design: .rounded))
            }
            .frame(width: 44, height: 44)
            nativeKeyboardDirectionButton(.down, symbol: "chevron.down", size: 44)
            nativeKeyboardDirectionButton(.right, symbol: "chevron.right", size: 44)
            nativeKeyboardEditingButtons(width: 44, iconOnly: true)
        }
        .frame(width: RemoteWindowLayout.keyboardRowWidth, height: 44)
    }

    private func nativeKeyboardDirectionButton(_ key: RemoteKey, symbol: String, size: CGFloat) -> some View {
        RemoteKeyButton(key: key, symbol: symbol, repeats: true) { sendNativeKeyboardControl(.press(key)) }
            .frame(width: size, height: size)
    }

    @ViewBuilder private func nativeKeyboardEditingButtons(width: CGFloat, iconOnly: Bool = false) -> some View {
        KeyboardClearButton(iconOnly: iconOnly) { sendNativeKeyboardControl(.clear) }
            .frame(width: width, height: 44)
        nativeKeyboardToggle(width: width, hidden: hidesNativeKeyboard) {
            setNativeKeyboardHidden(!hidesNativeKeyboard)
        }
    }

    private func nativeKeyboardToggle(width: CGFloat, hidden: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: hidden ? "keyboard" : "keyboard.chevron.compact.down")
                .frame(width: width, height: 44)
                .background(KeySurface(shape: RoundedRectangle(cornerRadius: 12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hidden ? "Show keyboard" : "Hide keyboard")
        .accessibilityIdentifier("remoteNativeKeyboardToggle")
        .disabled(model.typesLive && !model.canSendKeyboardPadText)
    }

    private func setNativeKeyboardHidden(_ hidden: Bool) {
        if hidden && model.typesLive { liveKeyboardInput.cancel() }
        hidesNativeKeyboard = hidden
        if !model.typesLive {
            draftFocused = !hidden
            if hidden {
                // A rotated field can still own the UIKit keyboard when SwiftUI removes it.
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
    }

    private func sendNativeKeyboardControl(_ command: LiveKeyboardCommand) {
        if keyboardNavigationIsActive && model.keyboardNavigationUsesSeparateTransport, command.navigationKey != nil {
            liveKeyboardInput.send(command, to: model, isActive: { keyboardNavigationIsActive })
        } else if model.typesLive && nativeKeyboardIsActive {
            liveKeyboardInput.send(command, to: model, isActive: { model.typesLive && nativeKeyboardIsActive })
        } else {
            model.dispatchKeyboardInput(command)
        }
    }

    private var adaptiveRemote: some View {
        GeometryReader { geometry in
            let visibleLayout = geometry.remoteWindowLayout(bookRemoteOnRight: bookRemoteOnRight)
            let layout = windowLayoutWithoutKeyboard.flatMap { $0.arrangement == .tabletop ? $0 : nil } ?? visibleLayout
            let tabletop = layout.arrangement == .tabletop
            let book = layout.arrangement == .book
            let tablet = UIDevice.current.userInterfaceIdiom == .pad
            let split = usesCompanion && !book && !tabletop
            let windowHeight = windowLayoutWithoutKeyboard?.controls.height ?? layout.controls.height
            let editing = mode == .keyboard && selectedTab.wrappedValue == .remote
            let tabletopTyping = tabletop && editing
            // Opening a menu can dismiss the keyboard. Its source must survive that
            // resize for the entire UIKit presentation animation.
            let bounds = (split ? windowLayoutWithoutKeyboard : nil)?.controls ?? layout.controls
            let paneID = [bounds.minX, bounds.minY, bounds.width, bounds.height]
            let availableHeight = geometry.size.height
            let compactTablet = tablet && geometry.size.width < 640
            // Keep recovery in the main view so the pairing sheet can present there.
            let canEditInline = tabletop || !compactTablet || !model.canSendKeyboardPadText
            let showsInlineKeyboard = editing && canEditInline
            // Accessibility sizes use one pane. Reserve the same scrollable toolbar there
            // so the input picker and draft never have to share space with the D-pad.
            let shortLandscape = layout.isFlat && layout.controls.width >= 560 && windowHeight < 480
            let tightKeyboard = showsInlineKeyboard && shortLandscape &&
                (!split || !visibleLayout.fitsLandscapeKeyboardColumn)
            // On the folded display, recovery and a multiline error can outgrow portrait too.
            let scrollsKeyboard = tightKeyboard || (foldedKeyboard && !split && StatusBanner.content(for: model) != nil)
            // Leave space for the tool header and TV controls above the software keyboard.
            let keyboardHeaderInPanel = editing && split && shortLandscape && visibleLayout.controls.height < 300
            let controlsCovered = usesCompanion &&
                (mode == .keypad || selectedTab.wrappedValue == .watch || showsBookApps.wrappedValue)
            let needsStandaloneControls = !usesCompanion && model.current != nil &&
                (tablet ? !tabletShowsFullControls : model.remoteControlMode.isGestureMode || editing)
            // Presenting the menu can dismiss the keyboard. Keep its contents stable across that resize.
            let actions = paneTools(fullWidth: split ? landscapePreference : nil,
                                    offersControls: needsStandaloneControls || (shortLandscape && editing) || controlsCovered,
                                    showsHeader: (split || tightKeyboard) && windowHeight < 480)
            let wide = UIDevice.current.userInterfaceIdiom == .phone && usesSystemToolbar && layout.hasWideFlatSurface
            let showsBookPlayback = book && !model.navigationStyle.isGestureMode && mode != .keyboard &&
                !dynamicTypeSize.isAccessibilitySize && layout.controls.height >= 460

            ZStack {
                VStack(spacing: 0) {
                    // The Duo toolbar can resize the controls while presenting a sheet.
                    // Reset moving inputs without dismissing the playback destination picker.
                    keyboardViewport(editing: showsInlineKeyboard && (shortLandscape || foldedKeyboard),
                                     scrolls: scrollsKeyboard, height: layout.controls.height) {
                        VStack(spacing: 0) {
                            if tabletop && !tabletopTyping && layout.controls.height >= 250 {
                                tabletopNavigation(bufferedTyping: false)
                            }
                            HStack(alignment: .top, spacing: 0) {
                                if split || tightKeyboard {
                                    landscapeRemote(showsInlineKeyboard: showsInlineKeyboard, tightKeyboard: tightKeyboard,
                                                    compact: windowHeight < 480, keyboardHeaderInPanel: keyboardHeaderInPanel,
                                                    bounds: paneID)
                                        .environment(\.remoteControlScale, min(1.32, max(1, layout.controls.width / 960)))
                                } else if tablet {
                                    tabletRemote(width: layout.controls.width, canEditInline: canEditInline)
                                } else if tabletop {
                                    tabletopInputPane
                                } else {
                                    remote(showHeader: !book, book: book, wide: wide, compactHeight: layout.usesTrailingShortcuts,
                                           showsShortcuts: !usesSystemToolbar && !book && !layout.usesTrailingShortcuts,
                                           showsInlineKeyboard: canEditInline)
                                    if !usesSystemToolbar && layout.usesTrailingShortcuts {
                                        shortcutColumn
                                    }
                                }
                            }
                            if (shortLandscape || foldedKeyboard) && showsInlineKeyboard && !model.typesLive {
                                if scrollsKeyboard { Spacer(minLength: 0) }
                                draftEntry
                                    .fixedSize(horizontal: false, vertical: scrollsKeyboard)
                                    .id("keyboardDraft")
                                    .padding(.horizontal, shortLandscape ? 8 : 20)
                                    .padding(.top, shortLandscape ? 2 : 6)
                                    .padding(.bottom, shortLandscape ? 2 : 0)
                            } else if tablet && !usesCompanion && !tightKeyboard && showsInlineKeyboard {
                                inlineKeyboardEditor.padding(.vertical, 8)
                            }
                        }
                    }
                    .id(layout.arrangement)
                    .id(usesSystemToolbar)
                    .id(editing || split ? [] : paneID)
                    if showsBookPlayback && activeShortcut == .watch {
                        WatchPlaybackDock(placement: .book)
                    }
                }
                .frame(width: layout.controls.width, height: layout.controls.height)
                .position(x: layout.controls.midX, y: layout.controls.midY)

                if let companion = layout.companion {
                    let visibleHeight = tabletopTyping ? min(companion.height, max(0, availableHeight - companion.minY)) : companion.height
                    Group {
                        if tabletop {
                            VStack(spacing: 0) {
                                tabletopHeader
                                // Typing occupies the lower pane with the system keyboard.
                                if tabletopTyping || layout.controls.height < 250 {
                                    tabletopNavigation(bufferedTyping: tabletopTyping && !model.typesLive)
                                }
                                if showsBookApps.wrappedValue {
                                    TVAppsPane(showsTVName: false, onClose: closeTool)
                                } else if selectedTab.wrappedValue == .watch {
                                    companionWatch(showsPlaybackDock: false, showsSettings: false, compactLibrarySetup: true)
                                } else if mode == .keypad {
                                    inputToolHeader.padding(.horizontal, 20)
                                    tabletopNumbers
                                } else {
                                    if tabletopTyping { inputToolHeader.padding(.horizontal, 20) }
                                    tabletopCompanion(keyboard: tabletopTyping)
                                }
                            }
                            .id([companion.minX, companion.minY, companion.width, companion.height])
                        } else {
                            bookCompanion(showsPlaybackDock: showsBookPlayback)
                                .clipped()
                        }
                    }
                    .frame(width: companion.width, height: visibleHeight)
                    .position(x: companion.midX, y: companion.minY + visibleHeight / 2)
                }
            }
            // Short Tabletop moves the navigation row (and its menu) into the companion pane.
            .environment(\.remoteTools, actions)
            // The keyboard changes the available height. Keep its responder outside the layout's identity.
            .background(alignment: .topLeading) {
                if showsInlineKeyboard && model.typesLive {
                    RemoteLiveKeyboardInput(input: liveKeyboardInput, isActive: { model.typesLive && nativeKeyboardIsActive }) {
                        if model.typesLive { setNativeKeyboardHidden(true) }
                    }
                }
            }
            .onChange(of: model.showingKeyboard) { _, presented in
                // Explicit dismissal ends the tool even after the window changed size.
                if !presented && model.keyboardSheetContinuesPadEditing {
                    model.closeRemoteTool()
                }
            }
            .onChange(of: showsInlineKeyboard && pageIsActive(), initial: true) { _, active in
                if active { model.transferKeyboardToInlineEditor() }
            }
            .onChange(of: draftFocused) { _, focused in
                if focused { hidesNativeKeyboard = false }
                else if showsInlineKeyboard && !model.typesLive && nativeKeyboardIsActive { hidesNativeKeyboard = true }
            }
            .onChange(of: layout.controls) { _, _ in heldHardwareKeys.removeAll() }
            .onChange(of: layout.arrangement) { _, _ in heldHardwareKeys.removeAll() }
            .onChange(of: usesSystemToolbar) { _, _ in heldHardwareKeys.removeAll() }
            .onChange(of: tabletRemoteOnRight) { _, _ in heldHardwareKeys.removeAll() }
        }
    }

    // Keep the field and the menu mounted as the keyboard changes height or the Duo rotates.
    // A short window can scroll the navigation, recovery, draft and full error as one unit.
    @ViewBuilder
    private func keyboardViewport<Content: View>(editing: Bool, scrolls: Bool, height: CGFloat,
                                                  @ViewBuilder content: @escaping () -> Content) -> some View {
        if editing {
            ScrollViewReader { proxy in
                ScrollView {
                    content()
                        .frame(height: scrolls ? nil : height)
                        .frame(minHeight: height, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: draftSendFailed) { _, failed in
                    if failed && scrolls { proxy.scrollTo("keyboardDraft", anchor: .bottom) }
                }
            }
        } else {
            content()
        }
    }

    private var activeShortcut: RemoteShortcutLayout.Shortcut? {
        // Apps can cover Watch, and Watch can cover a Tabletop keyboard draft.
        if showsBookApps.wrappedValue { return .apps }
        if selectedTab.wrappedValue == .watch { return .watch }
        switch mode {
        case .keyboard: return .keyboard
        case .keypad: return .numbers
        case .dpad: return nil
        }
    }

    private func finishTyping() {
        if mode == .keyboard { setNativeKeyboardHidden(true) }
    }

    private func openNumbers() {
        finishTyping()
        toolActions.numbers()
    }

    private func openApps() {
        let leavingKeyboard = mode == .keyboard && !usesCompanion
        finishTyping()
        if leavingKeyboard {
            // Let the inline input resign before presenting the standalone sheet.
            // Starting both transitions together can leave UIKit animating indefinitely.
            DispatchQueue.main.async { toolActions.apps() }
        } else {
            toolActions.apps()
        }
    }

    private func closeTool() {
        if activeShortcut == .watch {
            selectedTab.wrappedValue = .remote
            return
        }
        finishTyping()
        if showsBookApps.wrappedValue { showsBookApps.wrappedValue = false }
        else { model.closeRemoteTool() }
    }

    @ViewBuilder private var inputToolHeader: some View {
        switch activeShortcut {
        case .keyboard where !model.showingKeyboard:
            RemoteToolHeader(title: "Keyboard", closeTitle: "Close Keyboard", close: closeTool)
        case .numbers:
            RemoteToolHeader(title: "Number pad", closeTitle: "Close number pad", close: closeTool)
        default:
            EmptyView()
        }
    }

    private func companionWatch(showsPlaybackDock: Bool, showsSettings: Bool, compactLibrarySetup: Bool = false,
                                expansion: Binding<Bool>? = nil) -> some View {
        WatchScreen(playbackInRemotePane: showsPlaybackDock, inCompanionPane: true, showsSettings: showsSettings,
                    compactLibrarySetup: compactLibrarySetup, openApps: toolActions.apps,
                    expansion: expansion, returnToRemote: closeTool)
    }

    // A temporary tool can use both panes without overwriting the underlying mode's choice.
    private var landscapePreference: Binding<Bool>? {
        guard selectedTab.wrappedValue == .remote, !showsBookApps.wrappedValue else { return nil }
        switch model.remoteControlMode {
        case .standard: return $fullWidthDPad
        case .eyesFree: return $fullWidthJoystick
        case .cursor: return $fullWidthCursor
        case .keyboard, .keypad: return nil
        }
    }

    // On the folded Duo, reserve Close beside the controls so it stays below
    // Home even if the controls scroll or a connection prompt replaces them.
    @ViewBuilder
    private func keyboardToolRow<Controls: View>(@ViewBuilder controls: () -> Controls) -> some View {
        if foldedKeyboard {
            HStack(alignment: .top, spacing: 8) {
                controls().frame(maxWidth: .infinity)
                closeKeyboardButton
            }
        } else {
            controls()
        }
    }

    private var compactKeyboardControls: some View {
        keyboardToolRow {
            HStack(spacing: 12) {
                if model.canSendKeyboardPadText {
                    keyboardButtonRow
                } else {
                    keyboardRecovery
                }
                if model.supportsLiveTyping {
                    KeyboardInputPicker(compact: foldedKeyboard || dynamicTypeSize.isAccessibilitySize)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var keyboardRecovery: some View {
        HStack(spacing: 8) {
            if !foldedKeyboard { TVSelectionButton().frame(minHeight: 44) }
            if let action = StatusBanner.content(for: model)?.action {
                StatusBanner.actionButton(action, minimumHeight: 44)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private func paneTools(fullWidth: Binding<Bool>?, offersControls: Bool, showsHeader: Bool) -> RemoteToolActions {
        var actions = toolActions
        actions.fullWidth = fullWidth
        actions.sidePanelOnLeft = tabletRemoteOnRight
        actions.activeTool = activeShortcut.map { ($0, closeTool) }
        if keyboardNavigationIsActive && model.keyboardNavigationUsesSeparateTransport {
            actions.keyboardSearch = { sendNativeKeyboardControl(.press(.search)) }
        }
        actions.numbers = openNumbers
        actions.apps = openApps
        if showsTabletopWatchShortcut {
            actions.watch = { selectedTab.wrappedValue = .watch }
        }
        actions.offersTVControls = offersControls
        actions.showPanelHeader = showsHeader
        actions.usesSystemToolbar = usesSystemToolbar
        return actions
    }

    private func landscapeRemote(showsInlineKeyboard: Bool, tightKeyboard: Bool, compact: Bool,
                                 keyboardHeaderInPanel: Bool, bounds: [CGFloat]) -> some View {
        let fullWidth = landscapePreference?.wrappedValue == true
        let expandedBrowser = browserExpansion?.wrappedValue == true
        let showsCompanion = !fullWidth && !tightKeyboard
        return VStack(spacing: compact ? 4 : 12) {
            if foldedKeyboard {
                // The compact keyboard row already provides the connection recovery action.
                TopBar()
                    .environment(\.remoteControlScale, 44.0 / 48)
                    .padding(.horizontal, 8)
            } else if !expandedBrowser && (!compact || (fullWidth && StatusBanner.content(for: model) != nil)) {
                remoteHeader(showTV: true, showsShortcuts: !usesSystemToolbar)
                    .padding(.horizontal, 20)
            }
            HStack(spacing: 0) {
                // Resize the mounted browser so search focus and scroll position survive the toggle.
                if !expandedBrowser {
                    primaryPane(compact: compact, showsInlineKeyboard: showsInlineKeyboard,
                                tightKeyboard: tightKeyboard, fullWidth: fullWidth)
                        .environment(\.layoutDirection, layoutDirection)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(fullWidth)
                        .id(showsInlineKeyboard ? [] : bounds)
                    if showsCompanion { Divider() }
                }
                if showsCompanion {
                    bookCompanion(showsPlaybackDock: false, flat: true, compact: compact,
                                  keyboardHeaderInPanel: keyboardHeaderInPanel)
                        .environment(\.layoutDirection, layoutDirection)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .environment(\.layoutDirection, tabletRemoteOnRight ? .rightToLeft : .leftToRight)
            .id(tabletRemoteOnRight)
        }
        .padding(.top, compact ? 2 : 8)
        .overlay(alignment: .bottomTrailing) { inputLog }
    }

    private var closeKeyboardButton: some View {
        ToolHeaderButton(symbol: "xmark", title: "Close Keyboard", action: closeTool)
            .accessibilityIdentifier("closeRemoteTool")
    }

    private func primaryPane(compact: Bool, showsInlineKeyboard: Bool, tightKeyboard: Bool, fullWidth: Bool) -> some View {
        VStack(spacing: compact && mode == .keyboard ? 4 : 8) {
            switch model.navigationStyle {
            case .eyesFree:
                JoystickScreen(compactHeight: compact, pageIsActive: pageIsActive)
            case .cursor:
                CursorScreen(compactHeight: compact, wide: true, scrollStripOnLeading: tabletPadOnLeading,
                             swapSides: { tabletRemoteOnRight.toggle() }, pageIsActive: pageIsActive)
            case .keyboard:
                // Keep the menu mounted when presenting it dismisses the system
                // keyboard and makes room for the second column again.
                HStack(spacing: 12) {
                    navigationRow(enabled: model.remoteCommandsAvailable, compact: compact) { sendNavigation($0) }
                    if tightKeyboard && !foldedKeyboard { closeKeyboardButton }
                }
                if tightKeyboard {
                    compactKeyboardControls
                } else {
                    keyboardControls(showsInlineKeyboard: showsInlineKeyboard, maximumPadSize: 420)
                    if compact && showsInlineKeyboard && model.supportsLiveTyping { KeyboardInputPicker() }
                }
            case .standard, .keypad:
                navRow
                DPadView()
                    .frame(maxWidth: fullWidth ? .infinity : 440, maxHeight: fullWidth ? .infinity : 440)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, compact ? 8 : 16)
        .padding(.bottom, compact ? 2 : 10)
    }

    private func bookCompanion(showsPlaybackDock: Bool, flat: Bool = false, compact: Bool = false,
                               keyboardHeaderInPanel: Bool = false) -> some View {
        VStack(spacing: 0) {
            if showsBookApps.wrappedValue {
                TVAppsPane(showsTVName: !flat || compact || browserExpansion?.wrappedValue == true,
                           expansion: flat ? browserExpansion : nil, onClose: closeTool)
            } else if selectedTab.wrappedValue == .watch {
                companionWatch(showsPlaybackDock: showsPlaybackDock,
                               showsSettings: browserExpansion?.wrappedValue == true || (!usesSystemToolbar && (!flat || compact)),
                               expansion: flat ? browserExpansion : nil)
            } else {
                if compact && model.remoteControlMode.isTool && !model.canSendKeyboardPadText {
                    keyboardRecovery.padding(.horizontal, 12)
                } else if (!flat || compact) && !(compact && mode == .keypad) && !keyboardHeaderInPanel {
                    remoteHeader(showTV: true, showsShortcuts: !usesSystemToolbar,
                                 powerOnRight: compact && !tabletRemoteOnRight)
                        .padding(.horizontal, 12)
                }
                if model.remoteControlMode.isTool {
                    inputToolHeader
                        .padding(.horizontal, 16)
                        .padding(.vertical, compact ? 2 : 6)
                }
                if mode == .keypad {
                    KeypadView()
                        .frame(maxWidth: 380, maxHeight: 380)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GeometryReader { viewport in
                        // Compose and the suggestion bar can shorten a wide Duo or
                        // iPad pane even when the window itself has regular height.
                        let shortGrid = mode == .keyboard && (compact || viewport.size.height < TVControls.gridHeight + 28)
                        let gridWithSwap = viewport.size.height - 28 - 14 - 44
                        ScrollView {
                            VStack(spacing: 14) {
                                if shortGrid {
                                    // The native suggestion bar can leave room for just two rows.
                                    let twoRows = viewport.size.height < 160 && viewport.size.width >= 338
                                    let available = twoRows ? (viewport.size.height - 18) / 2 : (viewport.size.height - 28) / 3
                                    TVControls(twoRows: twoRows, showsVolumeRocker: !usesSystemToolbar)
                                        .environment(\.remoteControlScale, min(48, max(44, available)) / 48)
                                } else if mode == .keyboard, let height = TVControls.gridKeyHeight(
                                    width: viewport.size.width - 24, height: gridWithSwap
                                ) {
                                    TVControls(showsVolumeRocker: !usesSystemToolbar)
                                        .transformEnvironment(\.remoteControlScale) { $0 = min($0, height / 48) }
                                } else {
                                    TVControls(showsVolumeRocker: !usesSystemToolbar)
                                }
                                if flat, let preference = landscapePreference {
                                    // Keep the three TV rows in view on short landscape phones.
                                    if !compact || viewport.size.height >= TVControls.gridHeight + 14 + 44 + 8 {
                                        panelActions(fullWidth: preference)
                                    }
                                } else if !compact {
                                    swapSidesButton(remoteOnRight: flat ? $tabletRemoteOnRight : $bookRemoteOnRight,
                                                    identifier: flat ? "ipadSwapSides" : "bookSwapSides")
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, compact || shortGrid ? 4 : 14)
                            .frame(maxWidth: 504)
                            .frame(maxWidth: .infinity, minHeight: viewport.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
                if mode == .keyboard && (!flat || !compact) && !model.showingKeyboard {
                    inlineKeyboardEditor
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
            }
        }
    }

    private func tabletRemote(width: CGFloat, canEditInline: Bool) -> some View {
        // The system keyboard changes the available height. Keep header and navigation sizing stable.
        let scale = min(1.32, max(1, width / 640))
        return VStack(spacing: 12) {
            TopBar()
            StatusBanner()
            switch model.remoteControlMode {
            case .eyesFree:
                JoystickScreen(compactHeight: true, pageIsActive: pageIsActive)
            case .cursor:
                CursorScreen(wide: true, scrollStripOnLeading: tabletPadOnLeading,
                             swapSides: { tabletRemoteOnRight.toggle() }, pageIsActive: pageIsActive)
            case .standard, .keypad, .keyboard:
                RemoteModeLayout {
                    navRow
                } controls: {
                    inputToolHeader
                    tabletPadContent(canEditInline: canEditInline)
                        .id(tabletRemoteOnRight)
                }
            }
        }
        .onPreferenceChange(RemotePaneControlsKey.self) { tabletShowsFullControls = $0 }
        .padding(.horizontal, width >= 760 ? 24 : 20)
        .padding(.top, 8)
        .environment(\.remoteControlScale, scale)
        .overlay(alignment: .bottomTrailing) { inputLog }
    }

    private func tabletPadContent(canEditInline: Bool) -> some View {
        GeometryReader { viewport in
            // A retained child can observe the new tool before its parent updates.
            let showsInlineKeyboard = mode == .keyboard && canEditInline
            let twoColumns = viewport.size.width >= 640 && !dynamicTypeSize.isAccessibilitySize &&
                (viewport.size.width > viewport.size.height || showsInlineKeyboard)
            if twoColumns && model.current != nil {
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
                    if mode == .keyboard {
                        keyboardControls(showsInlineKeyboard: showsInlineKeyboard, maximumPadSize: padSize)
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
                .preference(key: RemotePaneControlsKey.self, value: showsFullControls)
            } else if mode == .keyboard {
                VStack(spacing: 12) {
                    keyboardControls(showsInlineKeyboard: showsInlineKeyboard, maximumPadSize: 420)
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
                        .preference(key: RemotePaneControlsKey.self, value: gridKeyHeight != nil)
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
                    .frame(maxWidth: .infinity, minHeight: gridKeyHeight != nil ? height : height * 0.60)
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

    private func panelActions(fullWidth: Binding<Bool>) -> some View {
        let swap = swapSidesButton(remoteOnRight: $tabletRemoteOnRight, identifier: "ipadSwapSides")
        let hide = RemoteSidePanelButton(fullWidth: fullWidth, panelOnLeft: tabletRemoteOnRight, inline: true)
            .buttonStyle(.plain)
            .accessibilityIdentifier("remoteHideSidePanel")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { swap; hide }.fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 0) { hide; swap }
        }
    }

    private func swapSidesButton(remoteOnRight: Binding<Bool>, identifier: String) -> some View {
        Button {
            Haptics.tap()
            remoteOnRight.wrappedValue.toggle()
        } label: {
            Label("Swap Sides", systemImage: "arrow.left.arrow.right")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(remoteOnRight.wrappedValue ? "Move the main remote to the left" : "Move the main remote to the right")
        .accessibilityIdentifier(identifier)
    }

    private var tabletopHeader: some View {
        let recovery = StatusBanner.content(for: model)
        let pickerLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return pickerLayout {
            HStack(spacing: 8) {
                if !usesSystemToolbar { RemotePowerButton().frame(width: 44, height: 44) }
                tabletopTVPicker
                if !usesSystemToolbar { SettingsButton(diameter: 44) }
            }
            if let action = recovery?.action {
                StatusBanner.actionButton(action, minimumHeight: 44)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 16)
        .padding(.top, mode == .keyboard ? 4 : 8)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tabletopNavigation(bufferedTyping: Bool) -> some View {
        navigationRow(enabled: model.navigationStyle.isGestureMode
                      ? model.remoteInputAvailable && pageIsActive()
                      : model.remoteCommandsAvailable && (!bufferedTyping || model.state != .connecting),
                      compact: mode == .keyboard && selectedTab.wrappedValue == .remote) { key in
            if model.navigationStyle.isGestureMode {
                tabletopNavigationPress = RemoteNavigationPress(key: key)
            } else {
                guard !bufferedTyping || acceptBufferedTabletopNavigation() else { return }
                sendNavigation(key)
            }
        }
        .padding(.horizontal, tabletopNavigationInset)
        .padding(.vertical, 4)
    }

    private var tabletopNumbers: some View {
        GeometryReader { viewport in
            let sideBySide = viewport.size.width >= 460 && !dynamicTypeSize.isAccessibilitySize
            let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 12))
            ScrollView {
                layout {
                    KeypadView()
                        .frame(minWidth: 160, maxWidth: 300)
                        .frame(height: max(KeypadView.minimumHeight, min(300, viewport.size.height - 12)))
                    if model.current != nil {
                        TVControls().frame(maxWidth: 300)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func tabletopCompanion(keyboard: Bool) -> some View {
        let recovery = StatusBanner.content(for: model)
        let bufferedTyping = keyboard && !model.typesLive
        return VStack(spacing: 0) {
            GeometryReader { geometry in
                let height = geometry.size.height
                // Scroll past optional status text before clipping the first row of controls.
                let bottomPadding: CGFloat = keyboard && recovery == nil
                    ? max(6, min(12, height - tabletopControlsHeight - 6)) : 12
                ScrollView {
                    VStack(spacing: 8) {
                        tabletopTVStatus(recovering: recovery != nil)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                tabletopHeaderHeight = $0
                            }
                        if keyboard {
                            tabletopKeyboardControls(in: geometry.size)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                    tabletopControlsHeight = $0
                                }
                        } else if model.current != nil {
                            TVControls()
                                .frame(maxWidth: 440)
                                .padding(.horizontal, 20)
                        }
                    }
                    .padding(.bottom, bottomPadding)
                    // Pin playback when the reported app changes, center the editing controls.
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height,
                           alignment: recovery == nil ? (keyboard ? .center : .bottom) : .top)
                }
                .defaultScrollAnchor(recovery == nil ? .bottom : .top)
                .scrollBounceBehavior(.basedOnSize)
                .id(recovery != nil)
            }
            if keyboard {
                HStack(spacing: 12) {
                    if model.supportsLiveTyping { KeyboardInputPicker() }
                    if bufferedTyping { draftEntry.frame(maxWidth: 480) }
                }
                .frame(maxWidth: 640)
                .padding(.horizontal, 20)
                .padding(.bottom, 4)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if keyboard { inputLog }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("remoteTVStatusPane")
    }

    private func tabletopKeyboardControls(in viewport: CGSize) -> some View {
        // Keep the separate Watch button only when the navigation row can't fit it.
        let row = RemoteShortcutLayout(width: viewport.width - 2 * tabletopNavigationInset, scale: 1,
                                       accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        let needsWatchButton = showsTabletopWatchShortcut && !row.shortcuts.contains(.watch)
        #if DEBUG
        let width = min(viewport.width, DemoMode.shortTabletopCompanionWidth ?? .infinity)
        #else
        let width = viewport.width
        #endif
        let minimumGap: CGFloat = width >= 640 ? 60 : 24
        let compactSize: CGFloat = 156
        let minimumPadSize: CGFloat = 128
        let controlsWidth = min(600, max(0, width - 40))
        let tvControlsWidth = min(220, max(0, controlsWidth - compactSize - minimumGap))
        let fitsSideBySide = !dynamicTypeSize.isAccessibilitySize
            && tvControlsWidth >= TVControls.minimumGridWidth(supports: model.supports)
        // Keep the TV picker and Clear visible when the upper pane has room for them.
        let sideButtons = controlsWidth >= 528 && fitsSideBySide
        let heightForPad = viewport.height - tabletopHeaderHeight - (sideButtons ? 32 : 82)
        let sideBySideSize = max(minimumPadSize, min(280, controlsWidth - tvControlsWidth
                                                      - minimumGap - (sideButtons ? 84 : 0), heightForPad))
        let stackedSize = min(210, controlsWidth, max(minimumPadSize, heightForPad - (model.current == nil ? 0 : 176)))
        let keyHeight = min(48, max(44, (viewport.height - 32) / 3))
        let tvControls = TVControls(blocksMenuAndInputDuringReconnect: !model.typesLive)
            .environment(\.remoteControlScale, keyHeight / 48)
        return VStack(spacing: 12) {
            if model.current != nil {
                if fitsSideBySide {
                    HStack(spacing: 0) {
                        tvControls
                            .frame(width: tvControlsWidth)
                            .environment(\.layoutDirection, layoutDirection)
                        Spacer(minLength: minimumGap)
                            .frame(maxWidth: 64)
                        tabletopDirectionPad(size: sideBySideSize, showsWatch: needsWatchButton, sideButtons: sideButtons)
                            .environment(\.layoutDirection, layoutDirection)
                    }
                    // Keep the D-pad on the physical right in every language.
                    .environment(\.layoutDirection, .leftToRight)
                } else {
                    VStack(spacing: 12) {
                        tvControls
                        tabletopDirectionPad(size: stackedSize, showsWatch: needsWatchButton)
                    }
                }
            } else {
                tabletopDirectionPad(size: stackedSize, showsWatch: needsWatchButton)
            }
        }
        .frame(maxWidth: controlsWidth)
        .padding(.horizontal, 20)
    }

    private func tabletopDirectionPad(size: CGFloat, showsWatch: Bool, sideButtons: Bool = false) -> some View {
        let layout = sideButtons ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 8))
        let actions = sideButtons ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            DPadView(enabled: model.typesLive || model.state != .connecting) { key in
                guard model.typesLive || acceptBufferedTabletopNavigation() else { return }
                sendNativeKeyboardControl(.press(key))
            }
            .frame(width: size, height: size)
            actions {
                if showsWatch { tabletopWatchShortcut }
                KeyboardClearButton { sendNativeKeyboardControl(.clear) }
                    .frame(width: 64, height: 44)
                let hidden = model.typesLive ? hidesNativeKeyboard : !draftFocused
                nativeKeyboardToggle(width: 44, hidden: hidden) {
                    setNativeKeyboardHidden(!hidden)
                }
            }
        }
    }

    private var tabletopWatchShortcut: some View {
        Button {
            Haptics.selection()
            selectedTab.wrappedValue = .watch
        } label: {
            Image(systemName: "play.rectangle.on.rectangle")
                .frame(width: 44, height: 44)
                .background(KeySurface(shape: RoundedRectangle(cornerRadius: 12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Watch")
        .accessibilityIdentifier("tabletopKeyboardWatch")
        .keyboardShortcut("2", modifiers: .command)
    }

    private func acceptBufferedTabletopNavigation() -> Bool {
        guard model.state != .connecting else { return false }
        guard model.state == .connected, !model.isConnectionPaused else {
            model.reconnect()
            return false
        }
        return true
    }

    private var usesBufferedTabletopKeyboard: Bool {
        mode == .keyboard && !model.typesLive && windowLayoutWithoutKeyboard?.arrangement == .tabletop
    }

    private var draftEntry: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("Search or type…", text: $model.keyboardDraft)
                    .textFieldStyle(.plain)
                    .focused($draftFocused)
                    .task(id: nativeKeyboardIsActive) {
                        // Let the live responder resign before requesting the draft's insertion point.
                        await Task.yield()
                        guard !Task.isCancelled, !model.typesLive else { return }
                        draftFocused = nativeKeyboardIsActive
                    }
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit { sendDraft() }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Theme.well, in: RoundedRectangle(cornerRadius: 12))
                if !model.supportsLiveTyping && !usesBufferedTabletopKeyboard {
                    KeyCap(shape: RoundedRectangle(cornerRadius: 12), enabled: !model.keyboardDraft.isEmpty,
                           accessibilityLabel: String(localized: "Delete draft character"),
                           repeatAction: { request in await model.repeatTypeDelete(request: request) },
                           repeatRequiresCurrentConnection: false) {
                        model.typeDelete()
                    } label: {
                        Image(systemName: "delete.left")
                    }
                    .frame(width: 44, height: 44)
                }
                Button {
                    Haptics.tap()
                    sendDraft()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 44, height: 44)
                        .background(Theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.keyboardDraft.isEmpty)
                .opacity(model.keyboardDraft.isEmpty ? 0.45 : 1)
                .accessibilityLabel("Send text")
            }
            if draftSendFailed {
                Text("Couldn’t send text. Check your TV connection and try again.")
                    .font(.footnote)
                    .foregroundStyle(Theme.power)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sendDraft() {
        let draft = model.keyboardDraft
        let deviceID = model.currentID
        guard !model.typesLive, !draft.isEmpty else { return }
        liveKeyboardInput.afterNavigation(on: model) { ready in
            guard !model.typesLive, keyboardNavigationIsActive,
                  model.currentID == deviceID, model.keyboardDraft == draft else { return }
            draftSendFailed = !ready || !model.submitKeyboardPadText(draft)
            if !draftSendFailed {
                setNativeKeyboardHidden(true)
                if !model.supportsLiveTyping && !usesBufferedTabletopKeyboard { model.closeRemoteTool() }
            }
        }
    }

    private var tabletopTVPicker: some View {
        TVSelectionButton(scalesWithDynamicType: true)
            .accessibilityIdentifier("tabletopTVSelection")
    }

    private func tabletopTVStatus(recovering: Bool) -> some View {
        VStack(spacing: 12) {
            if let appName = model.lastReportedAppName {
                Label("Last reported app · \(appName)", systemImage: "play.tv")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .accessibilityLabel("Last reported app, \(appName)")
                    .accessibilityIdentifier("tabletopForegroundApp")
            }
            if recovering { StatusBanner(showsAction: false) }
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var tabletopInputPane: some View {
        Group {
            switch model.navigationStyle {
            case .keyboard:
                if selectedTab.wrappedValue == .watch {
                    DPadView().padding(12)
                }
            case .standard, .keypad:
                GeometryReader { viewport in
                    let height = viewport.size.height - 16
                    let padHeight = min(340, max(156, height))
                    ScrollView {
                        DPadView().frame(maxWidth: 440)
                            .frame(height: padHeight)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: viewport.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            case .eyesFree:
                JoystickScreen(compactHeight: true, showsNavigation: false,
                               navigationPress: tabletopNavigationPress, pageIsActive: pageIsActive)
            case .cursor:
                CursorScreen(compactHeight: true, surfaceOnly: true, tabletop: true,
                             navigationPress: tabletopNavigationPress, pageIsActive: pageIsActive)
            }
        }
        .padding(.horizontal, 20)
        .overlay(alignment: .bottomTrailing) {
            if mode != .keyboard { inputLog }
        }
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

    private func remote(showHeader: Bool, book: Bool = false, wide: Bool = false, compactHeight: Bool = false,
                        showsShortcuts: Bool = true, showsInlineKeyboard: Bool = false) -> some View {
        #if os(iOS)
        let phoneKeyboard = mode == .keyboard
        let inlineTVSelection = phoneKeyboard && compactHeight
        #else
        let phoneKeyboard = false
        let inlineTVSelection = false
        #endif
        let shortKeyboard = phoneKeyboard && usesSystemToolbar && !book && !wide
        return VStack(spacing: compactHeight || shortKeyboard ? 6 : 12) {
            if foldedKeyboard {
                TopBar()
            } else if !inlineTVSelection {
                remoteHeader(showTV: showHeader, showsShortcuts: showsShortcuts)
            }
            switch book ? model.navigationStyle : model.remoteControlMode {
            case .keyboard where phoneKeyboard:
                RemoteModeLayout(spacing: compactHeight || shortKeyboard ? 8 : 12) {
                    if inlineTVSelection {
                        HStack(spacing: 12) {
                            TVSelectionButton()
                                .frame(width: 144)
                                .frame(minHeight: 44)
                            navRow
                        }
                        StatusBanner()
                    } else if foldedKeyboard {
                        #if os(iOS)
                        navigationRow(enabled: model.remoteCommandsAvailable, compact: true) { sendNavigation($0) }
                            .labelStyle(.titleOnly)
                            .minimumScaleFactor(0.65)
                        #endif
                    } else {
                        navigationRow(enabled: model.remoteCommandsAvailable, compact: shortKeyboard) { sendNavigation($0) }
                    }
                } controls: {
                    #if os(iOS)
                    if !book && !foldedKeyboard { inputToolHeader }
                    keyboardControls(showsInlineKeyboard: showsInlineKeyboard, maximumPadSize: book || wide ? 380 : 340, editorHere: !book)
                    #endif
                }
            case .standard, .keyboard, .keypad:
                if book && mode == .keypad {
                    navRow
                    DPadView().padding(8)
                } else {
                    standardMode(compactHeight: compactHeight, book: book, wide: wide)
                }
            case .eyesFree:
                JoystickScreen(compactHeight: compactHeight, pageIsActive: pageIsActive)
            case .cursor:
                CursorScreen(compactHeight: compactHeight, wide: wide, pageIsActive: pageIsActive)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, foldedKeyboard ? 0 : 8)
        .frame(maxWidth: wide || compactHeight ? .infinity : 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottomTrailing) { inputLog }
    }

    @ViewBuilder private func remoteHeader(showTV: Bool, showsShortcuts: Bool, powerOnRight: Bool = false) -> some View {
        if showsShortcuts {
            TopBar(showsTVSelection: showTV, powerOnRight: powerOnRight)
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
                .accessibilityValue(model.demoInputHistory.joined(separator: ", "))
                .allowsHitTesting(false)
        }
        #endif
    }

    private func standardMode(compactHeight: Bool, book: Bool, wide: Bool) -> some View {
        let usesCompactPad = compactHeight && mode != .keyboard
        return RemoteModeLayout {
            navRow
        } controls: {
            #if os(iOS)
            if !book { inputToolHeader }
            #endif
            if wide && mode == .dpad {
                wideDirectionalControls
            } else if usesCompactPad {
                ScrollView {
                    HStack(alignment: .top, spacing: 16) {
                        pad.frame(height: mode == .keypad ? KeypadView.minimumHeight : 192)
                        if !book {
                            TVControls(showsVolumeRocker: !usesSystemToolbar)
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

    #if os(iOS)
    private var inlineKeyboardEditor: some View {
        VStack(spacing: 6) {
            if model.supportsLiveTyping { KeyboardInputPicker() }
            if !model.typesLive && !foldedKeyboard { draftEntry.frame(maxWidth: 420) }
        }
    }

    @ViewBuilder
    private func keyboardControls(showsInlineKeyboard: Bool, maximumPadSize: CGFloat, editorHere: Bool = false) -> some View {
        if selectedTab.wrappedValue == .watch {
            DPadView().padding(12)
        } else if showsInlineKeyboard {
            VStack(spacing: 6) {
                keyboardToolRow {
                    if foldedKeyboard, let recovery = StatusBanner.content(for: model) {
                        HStack(spacing: 12) {
                            Text(recovery.message)
                                .font(.footnote)
                                .foregroundStyle(Theme.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            keyboardRecovery
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .background(Theme.well, in: RoundedRectangle(cornerRadius: 16))
                    } else {
                        nativeKeyboardControls(maximumPadSize: maximumPadSize)
                    }
                }
                if editorHere {
                    inlineKeyboardEditor
                }
            }
        } else {
            VStack(spacing: 12) {
                GeometryReader { viewport in
                    let size = max(0, min(maximumPadSize, viewport.size.width - 16, viewport.size.height - 16))
                    DPadView()
                        .frame(width: size, height: size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                KeyboardSheetButton()
                    .accessibilityIdentifier("remoteKeyboardSheet")
                    // Rotation can create several intermediate layouts. Let the actual compact
                    // editor resume the draft, including when a blocking sheet closes.
                    .onChange(of: pageIsActive() && (model.remoteCommandsAvailable || model.showingKeyboard),
                              initial: true) { _, active in
                        guard active, model.remoteCommandsAvailable, model.canSendKeyboardPadText,
                              model.remoteControlMode == .keyboard else { return }
                        model.showKeyboard(continuingPadEditing: true)
                    }
                    .padding(.bottom, 8)
            }
        }
    }
    #endif

    private var wideDirectionalControls: some View {
        GeometryReader { geo in
            let size = min(380, max(170, geo.size.height - 24), geo.size.width * 0.55)
            ScrollView {
                HStack(spacing: 24) {
                    DPadView().frame(width: size, height: size)
                    TVControls(showsVolumeRocker: !usesSystemToolbar).frame(maxWidth: 340)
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
            let compactNumbers = mode == .keypad && padHeight < KeypadView.minimumHeight
            ScrollView {
                VStack(spacing: spacing) {
                    pad.frame(height: compactNumbers ? KeypadView.minimumHeight : padHeight)
                        .padding(.vertical, 4)
                    if mode != .keyboard && !book {
                        TVControls(showsVolumeRocker: !usesSystemToolbar)
                    }
                }
                .padding(.bottom, compactNumbers ? 4 : 20)
                .frame(maxWidth: wide ? geo.size.width * 0.88 : 440)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var navRow: some View {
        navigationRow(enabled: model.remoteCommandsAvailable) { sendNavigation($0) }
    }

    private func navigationRow(enabled: Bool, compact: Bool = false, send: @escaping (RemoteKey) -> Void) -> some View {
        let showsStyle = mode == .dpad || (mode == .keypad && usesCompanion)
        return RemoteNavigationRow(selection: Binding(get: { model.remoteStyle }, set: model.selectRemoteMode),
                            modes: model.availableRemoteModes, enabled: enabled,
                            back: { send(.back) }, home: { send(.home) },
                            showsSelection: showsStyle, compact: compact)
    }

    private func sendNavigation(_ key: RemoteKey) {
        guard model.supports(key) else { return }
        Haptics.tap()
        #if os(iOS)
        if mode == .keyboard || liveKeyboardInput.hasPending {
            sendNativeKeyboardControl(.press(key))
            return
        }
        #endif
        model.press(key)
    }

    @ViewBuilder private var pad: some View {
        switch mode {
        case .dpad: DPadView()
        case .keyboard:
            #if os(macOS)
            KeyboardPadView()
            #else
            DPadView()
            #endif
        case .keypad: KeypadView()
        }
    }

    private var volume: some View {
        Rocker(label: String(localized: "VOL"), up: .volumeUp, down: .volumeDown, upSymbol: "plus", downSymbol: "minus")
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
        guard pageIsActive(), model.remoteCommandsAvailable,
              press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        #if os(iOS)
        if mode == .keyboard && (selectedTab.wrappedValue != .remote || (model.typesLive && !model.canSendKeyboardPadText)) {
            return .ignored
        }
        #endif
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
            #if os(iOS)
            toolActions.keyboard()
            #else
            model.showKeyboardShortcut()
            #endif
            return .handled
        }
        guard let key else { return .ignored }
        #if os(iOS)
        if usesBufferedTabletopKeyboard && !acceptBufferedTabletopNavigation() { return .ignored }
        if mode == .keyboard && key.isKeyboardNavigation {
            sendNativeKeyboardControl(.press(key))
            return .handled
        }
        #endif
        model.press(key)
        return .handled
    }

    /// With the keyboard pad showing, typing goes to the TV instead of triggering shortcuts.
    private func typeKey(_ press: KeyPress) -> KeyPress.Result? {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return nil }
        let command: LiveKeyboardCommand
        switch press.key {
        case .return:
            #if os(iOS)
            if !model.typesLive {
                sendDraft()
                return .handled
            }
            #endif
            command = .submit
        case .delete:
            command = .delete
        case .upArrow, .downArrow, .leftArrow, .rightArrow, .escape:
            return nil
        default:
            guard let c = press.characters.first, press.characters.count == 1, !c.isNewline,
                  c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
            command = .insert(press.characters)
        }
        #if os(iOS)
        if liveKeyboardInput.hasPending && model.typesLive && model.keyboardNavigationUsesSeparateTransport {
            liveKeyboardInput.send(command, to: model, isActive: { keyboardNavigationIsActive })
            return .handled
        }
        #endif
        model.dispatchKeyboardInput(command)
        return .handled
    }
}

#if os(iOS)
private struct RemotePaneControlsKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

#endif

struct TVControlsPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var showsHeader = false
    var usesSystemToolbar = false

    var body: some View {
        // Reuse the popover so presenting a second sheet cannot displace its anchor on Duo.
        VStack {
            if model.inputPicker == .controls, let tv = model.current {
                TVInputPicker(tv: tv, session: model.inputSessionID, returnToControls: { model.closeInputs(in: .controls) })
                    .id(model.inputSessionID)
                    .frame(idealHeight: 412)
            } else {
                controls.frame(idealHeight: showsHeader ? 330 : 290)
            }
        }
        .onDisappear { model.closeInputs(in: .controls) }
    }

    private var controls: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Text("TV Controls").font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close TV Controls")
                }
                if showsHeader {
                    if usesSystemToolbar {
                        TVSelectionButton().frame(minHeight: 44)
                    } else {
                        TopBar(powerOnRight: true)
                    }
                }
                TVControls(inputLocation: .controls)
            }
            .foregroundStyle(Theme.label)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: 360)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct TVControls: View {
    enum Content { case all, volume, volumeColumn }

    private static let gridSpacing: CGFloat = 10
    static let gridHeight: CGFloat = 3 * 48 + 2 * gridSpacing
    private static let minimumKeyWidth: CGFloat = 44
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
    #if os(iOS)
    @Environment(\.remoteTools) private var tools
    #endif
    var inputLocation: AppModel.InputPickerLocation = .sheet
    var content: Content = .all
    var showsSectionTitles = true
    var blocksMenuAndInputDuringReconnect = false
    var twoRows = false
    var showsVolumeRocker = true

    private static let menu = Control(key: .menu, symbol: "line.3.horizontal")
    private static let input = Control(key: .input, symbol: "rectangle.portrait.and.arrow.right")
    private static let info = Control(key: .info, symbol: "info.circle")
    private static let search = Control(key: .search, symbol: "magnifyingglass")
    private static let mute = Control(key: .mute, symbol: "speaker.slash.fill")
    private static let leadingUtilityColumn = [menu, info]
    private static let trailingUtilityColumn = [input, search]
    private static let channel: [Control] = [
        .init(key: .channelUp, symbol: "chevron.up", repeats: true),
        .init(key: .channelDown, symbol: "chevron.down", repeats: true),
    ]
    private static let volumeDown = Control(key: .volumeDown, symbol: "speaker.minus", repeats: true)
    private static let volumeUp = Control(key: .volumeUp, symbol: "speaker.plus", repeats: true)
    private static let volumeRocker = [volumeUp, volumeDown]
    private static let volume = [volumeDown, mute, volumeUp]
    private static let playback: [Control] = [
        .init(key: .rewind, symbol: "backward.fill", repeats: true), .init(key: .playPause, symbol: "playpause.fill"),
        .init(key: .fastForward, symbol: "forward.fill", repeats: true),
    ]
    private static let bottomRow = playback + [mute]

    static func minimumGridWidth(supports: (RemoteKey) -> Bool) -> CGFloat {
        let topColumns = [leadingUtilityColumn, trailingUtilityColumn, channel, volumeRocker]
            .filter { column in column.contains { supports($0.key) } }
            .count
        let bottomColumns = bottomRow.filter { supports($0.key) }.count
        let columns = max(topColumns, bottomColumns)
        return CGFloat(columns) * minimumKeyWidth + CGFloat(max(0, columns - 1)) * gridSpacing
    }

    var body: some View {
        if let device = model.current {
            Group {
                if content == .volumeColumn {
                    VStack(spacing: Self.volumeColumnSpacing) {
                        buttons(supported(Self.volumeRocker + [Self.mute]), height: Self.volumeColumnKeyHeight)
                    }
                } else if content == .all && !dynamicTypeSize.isAccessibilitySize {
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
        let leadingUtilities = supported(Self.leadingUtilityColumn)
        let trailingUtilities = supported(Self.trailingUtilityColumn)
        let showsChannel = !supported(Self.channel).isEmpty
        let showsVolume = showsVolumeRocker && !supported(Self.volumeRocker).isEmpty
        let needsTwoRows = twoRows || showsChannel || showsVolume
            || max(leadingUtilities.count, trailingUtilities.count) > 1
        let utilityHeight = needsTwoRows ? 96 * controlScale + gap : 48 * controlScale
        let bottomKeys = supported(Self.bottomRow)
        return VStack(spacing: gap) {
            if !leadingUtilities.isEmpty || !trailingUtilities.isEmpty || showsChannel || showsVolume ||
                (twoRows && !bottomKeys.isEmpty) {
                HStack(spacing: gap) {
                    if twoRows {
                        let utilities = supported([Self.menu, Self.input, Self.info, Self.search])
                        let columns = max(utilities.count, bottomKeys.count)
                        VStack(spacing: gap) {
                            HStack(spacing: gap) { buttons(utilities) }
                            HStack(spacing: gap) { buttons(bottomKeys) }
                        }
                        .frame(minWidth: CGFloat(columns) * Self.minimumKeyWidth + CGFloat(max(0, columns - 1)) * gap)
                    } else {
                        utilityColumn(leadingUtilities, height: utilityHeight)
                        utilityColumn(trailingUtilities, height: utilityHeight)
                    }
                    if showsChannel {
                        Rocker(label: String(localized: "CH"), up: .channelUp, down: .channelDown, upSymbol: "chevron.up", downSymbol: "chevron.down")
                            .frame(minWidth: Self.minimumKeyWidth, maxWidth: .infinity)
                    }
                    if showsVolume {
                        Rocker(label: String(localized: "VOL"), up: .volumeUp, down: .volumeDown, upSymbol: "plus", downSymbol: "minus")
                            .frame(minWidth: Self.minimumKeyWidth, maxWidth: .infinity)
                    }
                }
                .frame(height: utilityHeight)
            }
            if !twoRows && !bottomKeys.isEmpty {
                HStack(spacing: gap) { buttons(bottomKeys) }
            }
        }
    }

    @ViewBuilder private func utilityColumn(_ keys: [Control], height: CGFloat) -> some View {
        if !keys.isEmpty {
            let fillsColumn = keys.count == 1 && model.current?.brand == .roku
            VStack(spacing: Self.gridSpacing) {
                buttons(keys, height: fillsColumn ? height : nil)
            }
            .frame(minWidth: Self.minimumKeyWidth, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var groupedControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if content == .all {
                group("TV", keys: [Self.menu, Self.input, Self.info, Self.search])
                group("Channel", keys: Self.channel)
                group("Volume", keys: showsVolumeRocker ? Self.volume : [Self.mute])
                group("Playback", keys: Self.playback)
            }
            if content == .volume { group("Volume", keys: Self.volume) }
        }
    }

    private func supported(_ keys: [Control]) -> [Control] {
        keys.filter { model.supports($0.key) }
    }

    @ViewBuilder private func group(_ title: LocalizedStringResource, keys: [Control]) -> some View {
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
            let isRoku = model.current?.brand == .roku
            let isOptions = isRoku && item.key == .info
            let isLGInput = item.key == .input && model.current?.brand == .lg
            let needsPairing = isLGInput && !model.canShowInputs
            let label: String? = switch item.key {
            case .info where isRoku: String(localized: "Options")
            case .input where isRoku: String(localized: "TV Tuner")
            default: nil
            }
            RemoteKeyButton(key: item.key, symbol: isOptions ? "asterisk" : item.symbol,
                            repeats: item.repeats, label: label) {
                guard acceptsPress(item.key) else { return }
                #if os(iOS)
                if item.key == .search, let keyboardSearch = tools?.keyboardSearch {
                    keyboardSearch()
                    return
                }
                #endif
                if isLGInput {
                    model.showInputs(in: inputLocation)
                } else {
                    model.press(item.key)
                }
            }
            .disabled(!acceptsPress(item.key) || needsPairing)
            .opacity(needsPairing ? 0.45 : 1)
            .frame(minWidth: Self.minimumKeyWidth)
            .frame(height: height ?? 48 * controlScale)
        }
    }

    private func acceptsPress(_ key: RemoteKey) -> Bool {
        !blocksMenuAndInputDuringReconnect || model.state != .connecting || (key != .menu && key != .input)
    }
}

// MARK: - Top bar

private struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var controlScale
    var showsTVSelection = true
    var vertical = false
    var powerOnRight = false

    var body: some View {
        let buttonSize = 48 * controlScale
        let reservePowerSlot = showsTVSelection || model.supports(.power)
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            if powerOnRight {
                SettingsButton(diameter: buttonSize)
            } else if reservePowerSlot {
                RemotePowerButton().frame(width: buttonSize, height: buttonSize)
            }

            if showsTVSelection {
                TVSelectionButton()
            } else if !vertical {
                Spacer(minLength: 0)
            }

            #if os(macOS)
            KeyCap(shape: Circle(), accessibilityLabel: String(localized: "Keyboard")) {
                model.showKeyboardShortcut()
            } label: {
                Image(systemName: "keyboard").font(.system(size: 16 * controlScale, weight: .semibold))
            }
            .frame(width: buttonSize, height: buttonSize)
            .accessibilityIdentifier("remoteKeyboardShortcut")
            #endif
            if !powerOnRight {
                SettingsButton(diameter: buttonSize)
            } else if reservePowerSlot {
                RemotePowerButton().frame(width: buttonSize, height: buttonSize)
            }
        }
    }
}

struct RemotePowerButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var controlScale

    static func title(for brand: TVBrand?) -> String {
        brand == .lg ? String(localized: "Turn off TV") : String(localized: "Power")
    }

    var body: some View {
        if model.supports(.power) {
            powerKey
        } else {
            // Keep the TV name centered opposite Settings as Roku capabilities arrive.
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var powerKey: some View {
        // Samsung TVs can use a separate full power-off command.
        KeyCap(shape: Circle(), tint: Theme.power, accessibilityLabel: Self.title(for: model.current?.brand),
               holdAction: model.supports(.powerOff) ? { model.press(.powerOff) } : nil,
               holdName: String(localized: "Turn off TV")) {
            model.press(.power)
        } label: {
            Image(systemName: "power").font(.system(size: 18 * controlScale, weight: .bold)).foregroundStyle(Theme.power)
        }
    }
}

private struct TVSelectionButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.remoteControlScale) private var controlScale
    @ScaledMetric(relativeTo: .title2) private var scaledNameSize = 17.0
    var scalesWithDynamicType = false

    var body: some View {
        Button { model.showingDevices = true } label: {
            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    Text(model.current?.name ?? String(localized: "Choose a TV"))
                        .font(.system(size: (scalesWithDynamicType ? scaledNameSize : 17) * controlScale,
                                      weight: .semibold, design: .rounded))
                        .lineLimit(scalesWithDynamicType && dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                        .multilineTextAlignment(.center)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.secondary)
                }
                StatusLine(scalesWithDynamicType: scalesWithDynamicType)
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
    @ScaledMetric(relativeTo: .headline) private var scaledStatusSize = 12.0
    var scalesWithDynamicType = false

    var body: some View {
        let (text, color): (String, Color) = switch model.state {
        case .connected: (String(localized: "Connected"), Theme.accent)
        case .connecting: (String(localized: "Connecting…"), .yellow)
        case .pairing: (String(localized: "Pairing…"), .yellow)
        case .unpaired: (String(localized: "Not paired yet"), .orange)
        case .failed: (String(localized: "Not connected"), Theme.power)
        case .idle where model.current == nil: (String(localized: "No TV selected"), Theme.secondary)
        case .idle where model.remoteControlMode.isTool: (String(localized: "Not connected"), Theme.power)
        case .idle: (String(localized: "Ready"), Theme.secondary)
        }
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: (scalesWithDynamicType ? scaledStatusSize : 12) * controlScale, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: - Status banner

private struct StatusBanner: View {
    @Environment(AppModel.self) private var model
    var showsAction = true

    struct Action {
        let title: LocalizedStringResource
        let perform: () -> Void
    }

    struct Content {
        let symbol: String
        let title: LocalizedStringResource
        let message: String
        let action: Action?
    }

    var body: some View {
        if let content = Self.content(for: model) {
            card(content)
        }
    }

    static func content(for model: AppModel) -> Content? {
        guard let device = model.current else {
            return Content(symbol: "sparkle.magnifyingglass", title: "Let's find your TV",
                           message: String(localized: "Just a TV Remote can control Google TV, Android TV, Roku, Samsung and LG TVs on your local network."),
                           action: Action(title: "Find TVs") { model.showingDevices = true })
        }
        switch model.state {
        case .unpaired:
            return Content(symbol: "link", title: "Pair with \(device.name)", message: device.brand.pairingExplanation,
                           action: Action(title: "Pair") { model.startPairing() })
        case .idle where model.remoteControlMode.isTool:
            return Content(symbol: "wifi.exclamationmark", title: "Not connected", message: device.name,
                           action: Action(title: "Try again") { model.reconnect() })
        case .failed where model.isRelocating:
            return Content(symbol: "dot.radiowaves.left.and.right", title: "Looking for \(device.name)…",
                           message: String(localized: "It may have moved to a new address on your network."), action: nil)
        case .failed(let message):
            return Content(symbol: "wifi.exclamationmark", title: "Can't reach \(device.name)", message: message,
                           action: Action(title: "Try again") { model.reconnect() })
        default:
            return nil
        }
    }

    static func actionButton(_ action: Action, minimumHeight: CGFloat? = nil) -> some View {
        Button(action: action.perform) {
            Text(action.title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minHeight: minimumHeight)
                .background(Capsule().fill(Theme.accent))
                .foregroundStyle(.black)
        }
        .buttonStyle(.plain)
    }

    private func card(_ content: Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: content.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(content.title).font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(Theme.label)
                Text(content.message).font(.system(size: 13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                if let action = content.action {
                    if showsAction {
                        Self.actionButton(action).padding(.top, 4)
                    }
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
    @Environment(AppModel.self) private var model
    let app: TVApp
    let style: CatalogApp?
    let height: CGFloat
    var isRecent = false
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
        #if os(iOS)
        .contextMenu {
            if model.isShown(app) {
                Button("Remove from Favorites", systemImage: "star.slash") { model.setShown(app, false) }
            } else {
                Button("Add to Favorites", systemImage: "star") { model.setShown(app, true) }
            }
            if isRecent {
                Button("Remove from Recents", systemImage: "clock.badge.xmark") { model.removeRecentApp(app.id) }
            }
        }
        #endif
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
