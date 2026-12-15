import SwiftUI
#if os(iOS)
import BackgroundTasks
import UIKit
#endif

@main
struct OpenRemoteApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(OpenRemoteAppDelegate.self) private var appDelegate
    private var model: AppModel { appDelegate.model }
    #else
    @State private var model = AppModel()
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        #if os(macOS)
        .defaultSize(width: 420, height: 900)
        .windowResizability(.contentMinSize)
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        #endif
    }
}

#if os(iOS)
@MainActor
private final class OpenRemoteAppDelegate: NSObject, UIApplicationDelegate {
    // Use the same model for background wakes and the foreground scene.
    private(set) lazy var model = AppModel()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: RemoteActivityBackgroundExpiry.identifier,
                                        using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.handleRemoteActivityExpiry(task)
            }
        }
        return true
    }

    private func handleRemoteActivityExpiry(_ task: BGTask) {
        var completed = false
        @MainActor func complete(success: Bool) {
            guard !completed else { return }
            completed = true
            task.setTaskCompleted(success: success)
        }

        let cleanup = Task { @MainActor in
            guard !Task.isCancelled else { return }
            await model.expireRemoteActivityInBackground()
            complete(success: !Task.isCancelled)
        }
        task.expirationHandler = {
            cleanup.cancel()
            Task { @MainActor in complete(success: false) }
        }
    }
}
#endif

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage private var firstGuideState: FirstGuideState
    @State private var watchPath: [WatchLibraryRoute] = []
    @State private var watchBrowser = WatchBrowserState()

    private enum FirstGuideState: String {
        case unclassified, pending, handled
    }

    init() {
        #if DEBUG
        if DemoMode.isEnabled {
            let profile = DemoMode.guideTestProfile?.uuidString ?? "default"
            _firstGuideState = AppStorage(wrappedValue: .unclassified, "demoRemoteGuide.\(profile)")
            return
        }
        #endif
        _firstGuideState = AppStorage(wrappedValue: .unclassified, "remoteGuide.firstRun.v1")
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            VStack(spacing: 0) {
                WatchPlaybackStatus()
                remoteTabs
            }
            .environment(\.watchPath, $watchPath)
            .environment(\.watchBrowser, $watchBrowser)
            .onChange(of: watchPath) { _, path in
                watchBrowser.queries = watchBrowser.queries.filter { path.contains($0.key) }
                watchBrowser.selectedSeasons = watchBrowser.selectedSeasons.filter { path.contains($0.key) }
                watchBrowser.focusedSearch = nil
            }
        }
            .onChange(of: model.jellyfin.server) { _, server in
                watchPath.removeAll { $0.provider == .jellyfin && $0.server != server }
            }
            .onChange(of: model.plex.server) { _, server in
                watchPath.removeAll { $0.provider == .plex && $0.server != server }
            }
            .onChange(of: model.jellyfin.isEnabled) { _, enabled in
                if !enabled { watchPath.removeAll { $0.provider == .jellyfin } }
            }
            .onChange(of: model.plex.isEnabled) { _, enabled in
                if !enabled { watchPath.removeAll { $0.provider == .plex } }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if firstGuideState == .pending && model.remoteInputAvailable {
                    ViewThatFits {
                        HStack {
                            guideButton
                            Spacer()
                            skipGuideButton
                        }
                        VStack(alignment: .leading) {
                            guideButton
                            skipGuideButton
                        }
                    }
                    .padding(.horizontal)
                    .background(.bar)
                }
            }
            #if os(iOS)
            .background {
                VolumeButtons(isEnabled: scenePhase == .active && model.current != nil &&
                              model.supports(.volumeUp) && model.supports(.volumeDown)) { model.press($0) }
                    .frame(width: 1, height: 1)
            }
            #endif
            #if os(macOS)
            .frame(minWidth: 380, minHeight: 760)
            #endif
            .sheet(isPresented: $model.showingDevices, onDismiss: model.presentPendingRemoteShortcut) { DevicesSheet() }
            .sheet(isPresented: $model.showingRemoteGuide, onDismiss: model.presentPendingRemoteShortcut) {
                RemoteGuideSheet(showsCursor: model.supportsCursor)
            }
            #if os(iOS)
            .sheet(isPresented: $model.showingSettings, onDismiss: model.presentPendingRemoteShortcut) { SettingsView() }
            .sheet(isPresented: $model.showingLibrarySetup, onDismiss: model.presentPendingRemoteShortcut) {
                WatchLibrarySetupSheet()
            }
            .onOpenURL { model.handleRemoteShortcut($0) }
            #endif
            .sheet(isPresented: pairingPresented) { PairingSheet() }
            .animation(.snappy, value: model.state)
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: model.sceneDidBecomeActive()
                case .background: model.sceneDidEnterBackground()
                default: break
                }
            }
            .task {
                if firstGuideState == .unclassified {
                    firstGuideState = model.hadLocalPairingAtLaunch ? .handled : .pending
                }
                if scenePhase == .active { model.sceneDidBecomeActive() }
                if model.devices.isEmpty { model.showingDevices = true }
            }
    }

    private var guideButton: some View {
        Button {
            model.showingRemoteGuide = true
            firstGuideState = .handled
        } label: {
            Label("How to use the remote", systemImage: "questionmark.circle")
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("firstRemoteGuide")
    }

    private var skipGuideButton: some View {
        Button("Skip") { firstGuideState = .handled }
            .font(.subheadline)
            .frame(minHeight: 44)
            .accessibilityIdentifier("skipRemoteGuide")
    }

    @ViewBuilder
    private var remoteTabs: some View {
        #if os(iOS)
        #if compiler(>=6.4) && !IPHONE_SDK_27_0
        if #available(iOS 27.1, *) {
            DuoRemoteLayout()
        } else {
            MobileRemoteLayout().toolbar(.hidden)
        }
        #else
        MobileRemoteLayout().toolbar(.hidden)
        #endif
        #else
        RemoteTabs().toolbar(.hidden)
        #endif
    }

    private var pairingPresented: Binding<Bool> {
        Binding {
            if case .pairing = model.state { return true }
            return false
        } set: { presented in
            if !presented, case .pairing = model.state { model.cancelPairing() }
        }
    }
}

#if os(iOS) && compiler(>=6.4) && !IPHONE_SDK_27_0
@available(iOS 27.1, *)
private struct DuoRemoteLayout: View {
    @Environment(\.toolbarVerticalEdge) private var toolbarEdge

    var body: some View {
        MobileRemoteLayout(usesSystemToolbar: toolbarEdge != nil)
    }
}
#endif

#if os(iOS)
private struct MobileRemoteLayout: View {
    var usesSystemToolbar = false
    @State private var windowLayoutWithoutKeyboard: RemoteWindowLayout?

    var body: some View {
        ZStack(alignment: .top) {
            // Measure the fold across the whole window, including the area behind the keyboard.
            Color.clear
                .onGeometryChange(for: RemoteWindowLayout.self) { geometry in
                    geometry.remoteWindowLayout()
                } action: { windowLayoutWithoutKeyboard = $0 }
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .allowsHitTesting(false)
            GeometryReader { geometry in
                RemoteTabs(usesSystemToolbar: usesSystemToolbar,
                           initialIsBook: windowLayoutWithoutKeyboard == nil && geometry.remoteWindowLayout().arrangement == .book,
                           windowLayoutWithoutKeyboard: $windowLayoutWithoutKeyboard)
            }
        }
    }
}
#endif

enum RemoteTab: Int {
    case remote, watch
}

/// Owns tab selection across the standard layout and the two-pane Book layout.
private struct RemoteTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.watchPath) private var watchPath
    @AppStorage("page") private var storedTab = RemoteTab.remote.rawValue
    @State private var tab = RemoteTab.remote
    @State private var playbackSheet: WatchPlaybackSheet?
    private enum SheetDestination { case numbers, keyboard, apps }
    @State private var nextTool: SheetDestination?
    #if os(iOS)
    @State private var showsBookApps = false
    @AppStorage(RemoteScreen.layoutKey + "watch") private var fullWidthWatch = false
    @AppStorage(RemoteScreen.layoutKey + "apps") private var fullWidthApps = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var hidesNativeKeyboard = false
    #endif
    var usesSystemToolbar = false
    var initialIsBook = false
    var windowLayoutWithoutKeyboard: Binding<RemoteWindowLayout?> = .constant(nil)

    // Remote input callbacks can outlive the view update that created them.
    private var isBook: Bool {
        windowLayoutWithoutKeyboard.wrappedValue.map { $0.arrangement == .book } ?? initialIsBook
    }
    private var usesCompanion: Bool {
        #if os(iOS)
        return isBook || isTabletop || canSplitLandscape
        #else
        return false
        #endif
    }
    private var remoteIsActive: Bool { usesCompanion || tab == .remote }
    private var locksRemotePage: Bool { model.remoteControlMode.isGestureMode && remoteIsActive }

    #if os(iOS)
    private var isTabletop: Bool { windowLayout?.arrangement == .tabletop }

    private var windowLayout: RemoteWindowLayout? {
        windowLayoutWithoutKeyboard.wrappedValue
    }

    private var canSplitLandscape: Bool {
        windowLayout?.fitsSideBySideRemote == true && !dynamicTypeSize.isAccessibilitySize
    }

    // Apps can temporarily cover Watch. Only the visible browser controls its width.
    private var browserExpansion: Binding<Bool>? {
        guard canSplitLandscape else { return nil }
        if showsBookApps { return $fullWidthApps }
        return tab == .watch ? $fullWidthWatch : nil
    }

    private var showsRemoteControls: Bool {
        remoteIsActive && browserExpansion?.wrappedValue != true
    }

    // On the folded display the software keyboard leaves room for just the
    // two volume keys in the side toolbar. Keep Power and Settings by the TV.
    private var foldedKeyboard: Bool {
        guard usesSystemToolbar, model.remoteControlMode == .keyboard, let layout = windowLayout else { return false }
        return layout.isFlat && layout.controls.width < 640
    }

    private var landscape: Bool {
        guard let bounds = windowLayout?.controls else { return false }
        return bounds.width > bounds.height
    }

    private var showsTabletopWatchShortcut: Bool {
        isTabletop && tab == .remote && model.remoteControlMode == .keyboard &&
            model.remoteCommandsAvailable && !hidesNativeKeyboard
    }
    #endif

    var body: some View {
        @Bindable var model = model
        Group {
            #if os(iOS)
            mobileTabs
            #else
            if locksRemotePage {
                remote
            } else {
                desktopPages
            }
            #endif
        }
        #if os(macOS)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !locksRemotePage {
                PageSwitcher(tab: $tab)
            }
        }
        #endif
        .background(Theme.background.ignoresSafeArea())
        // A refresh can remove the mini player or the entire playback sidebar.
        // Keep the user's in-progress choice attached to the window.
        .environment(\.watchPlaybackSheet, $playbackSheet)
        .sheet(item: $playbackSheet) { sheet in
            switch sheet {
            case .controls: WatchPlaybackControlsSheet()
            case .players: WatchPlayerSheet()
            case .destination(let provider): WatchPlayerSheet(destinationProvider: provider)
            }
        }
        .sheet(isPresented: $model.showingKeyboard, onDismiss: finishToolSheet) {
            KeyboardSheet(continuesPadEditing: model.keyboardSheetContinuesPadEditing,
                          openNumbers: { nextTool = .numbers }, openApps: { nextTool = .apps })
        }
        .sheet(isPresented: $model.showingApps, onDismiss: finishToolSheet) {
            AppsSheet(openKeyboard: { nextTool = .keyboard }, openNumbers: { nextTool = .numbers })
        }
        .onAppear {
            #if os(iOS)
            // Activation restores an explicit startup tool before these observers run.
            if model.remoteControlMode.isTool {
                tab = .remote
                storedTab = tab.rawValue
                return
            }
            #endif
            tab = RemoteTab(rawValue: storedTab) ?? .remote
        }
        .onChange(of: tab) { _, new in storedTab = new.rawValue }
        .onChange(of: storedTab) { _, new in tab = RemoteTab(rawValue: new) ?? .remote }
        #if os(iOS)
        .onChange(of: tab) { _, next in
            showsBookApps = false
            if next == .watch && model.remoteControlMode == .keypad { model.closeRemoteTool() }
            if next == .remote && model.remoteControlMode == .keyboard { hidesNativeKeyboard = false }
        }
        .onChange(of: model.currentID) { _, _ in showsBookApps = false }
        .onChange(of: usesCompanion) { _, split in
            if split && model.showingApps {
                model.showingApps = false
                showsBookApps = true
            } else if !split && showsBookApps {
                showsBookApps = false
                model.showingApps = true
            }
        }
        .onChange(of: model.remoteControlMode) { presentRemoteMode() }
        .onChange(of: model.startupToolRevision) { presentRemoteMode() }
        .overlay(alignment: .leading) {
            if !usesCompanion, tab == .watch, !watchPath.wrappedValue.isEmpty {
                WatchBackSwipeZone {
                    if !watchPath.wrappedValue.isEmpty { watchPath.wrappedValue.removeLast() }
                }
            }
        }
        #endif
        #if os(iOS) && compiler(>=6.4) && !IPHONE_SDK_27_0
        .modifier(DuoRemoteToolbar(isVisible: usesSystemToolbar, showsActions: showsRemoteControls && !foldedKeyboard))
        #endif
    }

    private func finishToolSheet() {
        // Use the current layout after dismissal, even if the device rotated with a sheet open.
        #if os(iOS)
        let destination = nextTool
        nextTool = nil
        switch destination {
        case .keyboard: toolActions.keyboard()
        case .numbers: toolActions.numbers()
        case .apps: toolActions.apps()
        case nil: break
        }
        #endif
        model.presentPendingRemoteShortcut()
    }

    private var remote: some View {
        #if os(iOS)
        RemoteScreen(usesSystemToolbar: usesSystemToolbar, foldedKeyboard: foldedKeyboard,
                     pageIsActive: { showsRemoteControls },
                     selectedTab: $tab, showsBookApps: $showsBookApps, usesCompanion: usesCompanion,
                     browserExpansion: browserExpansion,
                     windowLayoutWithoutKeyboard: windowLayout,
                     showsTabletopWatchShortcut: showsTabletopWatchShortcut,
                     toolActions: toolActions,
                     hidesNativeKeyboard: $hidesNativeKeyboard)
        #else
        RemoteScreen(pageIsActive: { remoteIsActive })
        #endif
    }

    #if os(iOS)
    private func presentRemoteMode() {
        hidesNativeKeyboard = false
        if model.remoteControlMode.isTool {
            showsBookApps = false
            tab = .remote
        }
    }

    private var toolActions: RemoteToolActions {
        RemoteToolActions(keyboard: {
            showsBookApps = false
            tab = .remote
            hidesNativeKeyboard = false
            model.selectRemoteMode(.keyboard)
        }, numbers: {
            showsBookApps = false
            tab = .remote
            model.selectRemoteMode(.keypad)
        }, apps: {
            model.closeRemoteTool()
            if usesCompanion { showsBookApps = true }
            else { model.showingApps = true }
        }, watch: {
            model.closeRemoteTool()
            showsBookApps = false
            tab = .watch
        })
    }

    private var mobileTabs: some View {
        let coveredBySheet = model.showingApps || model.showingKeyboard
        return ZStack {
            // RemoteScreen owns the two panes in Book and stays mounted across postures.
            remote
                .opacity(remoteIsActive ? 1 : 0)
                .allowsHitTesting(remoteIsActive)
                .accessibilityHidden(!remoteIsActive || coveredBySheet)
            if !usesCompanion {
                WatchScreen(isActive: tab == .watch, openApps: toolActions.apps,
                            closeInHeader: landscape, returnToRemote: { tab = .remote })
                    .opacity(tab == .watch ? 1 : 0)
                    .allowsHitTesting(tab == .watch)
                    .accessibilityHidden(tab != .watch || coveredBySheet)
            }
        }
        .clipped()
    }
    #else
    private var desktopPages: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                remote
                    .containerRelativeFrame(.horizontal)
                    .id(RemoteTab.remote)
                WatchScreen(isActive: tab == .watch)
                    .containerRelativeFrame(.horizontal)
                    .id(RemoteTab.watch)
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding {
            tab
        } set: { new in
            if let new { tab = new }
        })
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .clipped()
        .contentShape(Rectangle())
    }
    #endif
}

#if os(iOS) && compiler(>=6.4) && !IPHONE_SDK_27_0
private struct DuoRemoteToolbar: ViewModifier {
    @Environment(AppModel.self) private var model
    let isVisible: Bool
    let showsActions: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content
                .toolbar {
                    if isVisible && showsActions { actions }
                    DuoVolumeControls()
                }
                .toolbar(isVisible ? .visible : .automatic, for: .navigationBar)
        } else {
            content
        }
    }

    @available(iOS 27.1, *)
    @ToolbarContentBuilder
    private var actions: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if model.supports(.powerOff) {
                RemotePowerButton().frame(width: 44, height: 44)
            } else {
                Button(RemotePowerButton.title(for: model.current?.brand), systemImage: "power") {
                    model.press(.power)
                }
                .tint(Theme.power)
            }
        }
        .axisBehavior(.verticalPreferred)
        .visibilityPriority(.high)

        ToolbarItem(placement: .topBarTrailing) {
            Button("Settings", systemImage: "gearshape.fill") { model.showingSettings = true }
        }
    }
}

@available(iOS 27.1, *)
private struct DuoVolumeControls: ToolbarContent {
    @Environment(AppModel.self) private var model
    @Environment(\.toolbarVerticalEdge) private var toolbarEdge

    var body: some ToolbarContent {
        if toolbarEdge != nil, model.current != nil {
            ToolbarItemGroup(placement: .bottomBar) {
                if model.supports(.volumeUp) {
                    volumeKey(.volumeUp, symbol: "speaker.plus")
                }
                if model.supports(.volumeDown) {
                    volumeKey(.volumeDown, symbol: "speaker.minus")
                }
            }
            .axisBehavior(.verticalPreferred)
            .visibilityPriority(.high)
        }
    }

    // Native toolbar buttons only fire once on a hold. Use the rocker's cancellable repeats.
    private func volumeKey(_ key: RemoteKey, symbol: String) -> some View {
        let deviceID = model.currentID
        let mode = model.remoteControlMode
        // A sheet owns its own volume keys. Stop repeats when the active surface changes.
        let remoteAvailable = model.remoteCommandsAvailable
        return KeyCap(shape: Circle(), accessibilityLabel: key.accessibilityName,
                      repeatAction: model.repeatAction(for: key), usesToolbarTracking: true) {
            model.press(key)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Theme.accent)
        }
        .frame(width: 44, height: 44)
        .environment(\.remoteRepeatIsCurrent, { _ in
            model.currentID == deviceID && model.remoteControlMode == mode &&
                model.remoteCommandsAvailable == remoteAvailable && !model.isConnectionPaused
        })
    }
}
#endif

extension View {
    // Each presented navigation stack owns its own system toolbar.
    @ViewBuilder
    func duoVolumeToolbar() -> some View {
        #if os(iOS) && compiler(>=6.4) && !IPHONE_SDK_27_0
        if #available(iOS 27.1, *) {
            toolbar { DuoVolumeControls() }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct PageSwitcher: View {
    static let height: CGFloat = 44
    @Binding var tab: RemoteTab

    var body: some View {
        HStack(spacing: 4) {
            tabButton(String(localized: "Remote"), systemImage: "av.remote", target: .remote, key: "1")
            tabButton(String(localized: "Watch"), systemImage: "play.rectangle.on.rectangle", target: .watch, key: "2")
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private func tabButton(_ title: String, systemImage: String, target: RemoteTab, key: KeyEquivalent) -> some View {
        Button {
            guard tab != target else { return }
            Haptics.selection()
            withAnimation(.snappy) { tab = target }
        } label: {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(tab == target ? Color.black : Theme.secondary)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(Capsule().fill(tab == target ? Theme.accent : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: .command)
        .accessibilityAddTraits(tab == target ? .isSelected : [])
    }
}
#endif
