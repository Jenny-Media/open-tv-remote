import Foundation
import Observation

typealias WaitForJellyfinOpen = @MainActor () async -> ContinuousClock.Instant?

@MainActor
@Observable
final class AppModel: TVDriverDelegate {
    enum InputPickerLocation { case sheet, controls }

    private(set) var devices: [TVDevice]
    let hadLocalPairingAtLaunch: Bool
    private(set) var currentID: String? = DeviceStore.currentID {
        didSet {
            if currentID != oldValue {
                inputPicker = nil
                directLaunchID = nil
                recentAppIDs.removeAll()
                jellyfinRokuLaunchUnconfirmed = false
                jellyfin.cancelPlayback()
                plex.cancelPlayback()
                plex.invalidatePlexPlayback()
            }
        }
    }
    private(set) var state: ConnectionState = .idle {
        didSet {
            if oldValue.isConnected != state.isConnected { inputSessionID = UUID() }
            // After a disconnect the TV may have moved focus to another text field.
            if oldValue.isConnected && !state.isConnected {
                resetLiveTyping()
            }
        }
    }
    private(set) var supportsCursor = false
    private(set) var installedApps: [TVApp]?
    private var reportedForegroundApp: String?
    var lastReportedAppName: String? { state.isConnected ? reportedForegroundApp : nil }
    /// True while we search the network for a saved TV that stopped answering at its old address.
    private(set) var isRelocating = false

    var showingDevices = false
    var showingKeyboard = false
    private(set) var keyboardSheetContinuesPadEditing = false
    var showingApps = false
    private(set) var inputPicker: InputPickerLocation?
    var inputSheetTV: TVDevice? { inputPicker == .sheet ? current : nil }
    var showingSettings = false
    var showingLibrarySetup = false
    var showingRemoteGuide = false
    private(set) var remoteControlMode: RemoteControlMode = .standard
    private let remoteModes = RemoteModePreferences()

    #if os(iOS)
    private(set) var remoteStyle: RemoteControlMode = .standard
    private(set) var startupTool: RemoteControlMode?
    private(set) var startupToolRevision = 0

    private(set) var keyboardInputMode: KeyboardInputMode = .live
    private(set) var supportsLiveTyping = false

    private var keyboardPreferenceID: String? {
        #if DEBUG
        if DemoMode.isEnabled {
            // Demo addresses can coincide with real TVs. Only a scoped UI test may persist a choice.
            guard let profile = UserDefaults.standard.string(forKey: "demoKeyboardProfile"),
                  let currentID else { return nil }
            return "demo.\(profile).\(currentID)"
        }
        #endif
        return currentID
    }

    private func restoreKeyboardMode() {
        supportsLiveTyping = driver?.typesLive == true
        keyboardInputMode = remoteModes.keyboardMode(for: keyboardPreferenceID, supportsLiveTyping: supportsLiveTyping)
    }

    func selectKeyboardMode(_ mode: KeyboardInputMode) {
        guard supportsLiveTyping, mode != keyboardInputMode else { return }
        resetLiveTyping()
        keyboardInputMode = mode
        remoteModes.setKeyboardMode(mode, for: keyboardPreferenceID)
    }

    func setStartupTool(_ mode: RemoteControlMode?) {
        startupTool = mode
        #if DEBUG
        if DemoMode.isEnabled { return }
        #endif
        remoteModes.setStartupTool(mode, for: currentID)
    }

    func closeRemoteTool() {
        guard remoteControlMode.isTool else { return }
        // Keep an unsent draft on the same TV. A TV switch always resets it.
        if remoteControlMode == .keyboard {
            cancelPendingTypeDelete()
            if typesLive { typed = "" }
        }
        remoteControlMode = remoteStyle
    }
    #else
    var remoteStyle: RemoteControlMode { remoteControlMode }
    #endif

    var navigationStyle: RemoteControlMode {
        #if os(iOS)
        if remoteControlMode == .keypad { return remoteStyle }
        #endif
        return remoteControlMode
    }

    var remoteInputAvailable: Bool {
        inputAvailability.allowsGestures
    }

    var remoteCommandsAvailable: Bool {
        inputAvailability.allowsCommands
    }

    private var inputAvailability: RemoteInputAvailability {
        RemoteInputAvailability(state: state, showingDevices: showingDevices,
                                showingKeyboard: showingKeyboard, showingApps: showingApps || inputPicker != nil,
                                showingSettings: showingSettings || showingRemoteGuide || showingLibrarySetup)
    }

    var availableRemoteModes: [RemoteControlMode] {
        supportsCursor ? [.standard, .keyboard, .keypad, .eyesFree, .cursor]
                       : [.standard, .keyboard, .keypad, .eyesFree]
    }

    func selectRemoteMode(_ mode: RemoteControlMode) {
        guard availableRemoteModes.contains(mode) else { return }
        #if os(iOS)
        if remoteControlMode == .keyboard && mode != .keyboard { closeRemoteTool() }
        remoteControlMode = mode
        guard !mode.isTool else { return }
        remoteStyle = mode
        #else
        remoteControlMode = mode
        #endif
        #if DEBUG
        if DemoMode.isEnabled { return }
        #endif
        remoteModes.save(mode, for: currentID)
    }

    #if os(iOS)
    let remoteActivity = AppModel.makeRemoteActivityController()
    private var pendingRemoteShortcut: URL?
    @ObservationIgnored private var isForeground = false

    private static func makeRemoteActivityController() -> RemoteActivityController {
        #if DEBUG
        if DemoMode.isEnabled {
            #if targetEnvironment(simulator)
            let allowsSystemAccess = UserDefaults.standard.bool(forKey: "demoLiveActivity")
            #else
            let allowsSystemAccess = false
            #endif
            var sessionData: Data?
            var options = RemoteActivityOptions(automatic: allowsSystemAccess)
            return RemoteActivityController(system: ActivityKitRemoteActivitySystem(allowsSystemAccess: allowsSystemAccess),
                                            load: { sessionData }, save: { sessionData = $0 },
                                            loadOptions: { options }, saveOptions: { options = $0 })
        }
        #endif
        return RemoteActivityController(system: ActivityKitRemoteActivitySystem(),
                                        scheduleBackgroundExpiry: RemoteActivityBackgroundExpiry.schedule)
    }
    #endif

    let discovery = Discovery()
    let jellyfin = WatchLibraryStore()
    let plex = WatchLibraryStore(provider: .plex)
    private(set) var jellyfinRokuLaunchUnconfirmed = false
    private nonisolated static let watchControlPreferenceKey = "watch.controlProvider.v1"
    var watchPlaybackProvider = UserDefaults.standard.string(forKey: AppModel.watchControlPreferenceKey)
        .flatMap(WatchProvider.init(rawValue:)) {
        didSet {
            guard watchPlaybackProvider != oldValue else { return }
            #if DEBUG
            let shouldSave = !DemoMode.isEnabled
            #else
            let shouldSave = true
            #endif
            if shouldSave {
                UserDefaults.standard.set(watchPlaybackProvider?.rawValue, forKey: Self.watchControlPreferenceKey)
            }
            plex.invalidatePlexPlayback()
        }
    }

    var watchLibraries: [WatchLibraryStore] { [jellyfin, plex].filter(\.isReady) }

    var watchPlaybackLibrary: WatchLibraryStore? {
        let libraries = watchLibraries
        let provider = watchPlaybackProvider ?? .jellyfin
        return libraries.first { $0.provider == provider } ?? libraries.first
    }

    private func reconcileWatchTVs(_ changes: TVDeviceChanges) {
        jellyfin.reconcileTVs(changes)
        plex.reconcileTVs(changes)
    }

    // A capability can change when the driver is replaced, even if the old driver stays silent.
    private var driver: TVDriver? {
        didSet {
            inputSessionID = UUID()
            supportsCursor = driver?.supportsCursor == true
            reportedForegroundApp = nil
        }
    }
    @ObservationIgnored private var directLaunchID: UUID? {
        didSet {
            awaitingRokuJellyfinLaunchResult = false
            jellyfinOpen = nil
        }
    }
    private struct JellyfinOpen {
        let dispatchDeadline: ContinuousClock.Instant
        let expiresWhileQueued: Bool
        var dispatchedAt: ContinuousClock.Instant?

        var joinUntil: ContinuousClock.Instant {
            dispatchedAt.map { $0 + .seconds(JellyfinAPI.requestTimeout) } ?? dispatchDeadline
        }

        var hasExpired: Bool { expiresWhileQueued && ContinuousClock.now >= dispatchDeadline }
    }
    @ObservationIgnored private var jellyfinOpen: JellyfinOpen?
    @ObservationIgnored private var awaitingRokuJellyfinLaunchResult = false
    @ObservationIgnored private var relocateTask: Task<Void, Never>?
    @ObservationIgnored private var relocationAttempted = false
    @ObservationIgnored private var pairingFeedback = PairingFeedback()

    var current: TVDevice? { devices.first { $0.id == currentID } }

    init() {
        #if DEBUG
        if DemoMode.isEnabled {
            hadLocalPairingAtLaunch = DemoMode.guideTestProfile == nil
            devices = DemoMode.devices
            configureWatchPlayback()
            let device = devices[0]
            currentID = device.id
            let driver = DemoDriver(device: device)
            driver.delegate = self
            self.driver = driver
            supportsCursor = driver.supportsCursor
            state = driver.state
            self.driver(driver, didReportForegroundAppPackage: DemoMode.foregroundAppPackage)
            if UserDefaults.standard.bool(forKey: "demoEyesFree") { remoteControlMode = .eyesFree }
            else if let raw = UserDefaults.standard.string(forKey: "padMode"),
                    let mode = RemoteControlMode(rawValue: raw) { remoteControlMode = mode }
            #if os(iOS)
            restoreKeyboardMode()
            if !remoteControlMode.isTool { remoteStyle = remoteControlMode }
            #endif
            switch DemoMode.sheet {
            case "apps": showingApps = true
            case "devices": showingDevices = true
            case "keyboard": showKeyboard()
            case "settings": showingSettings = true
            default: break
            }
            #if os(iOS)
            if UserDefaults.standard.bool(forKey: "demoConnectionPaused") { disconnectRemoteSession() }
            #endif
            return
        }
        #endif
        let localDevices = DeviceStore.load()
        devices = localDevices
        // Roku needs no pairing. A saved Roku alone is no evidence of a local connection.
        hadLocalPairingAtLaunch = localDevices.contains { $0.brand != .roku && $0.hasCredentials }
        configureWatchPlayback()
        #if os(iOS)
        NotificationCenter.default.addObserver(forName: RemoteActivityPersistence.actionNotification, object: nil, queue: .main) { [weak self] note in
            guard let event = note.object as? RemoteActivityActionEvent else { return }
            MainActor.assumeIsolated { self?.handleRemoteActivityAction(event) }
        }
        remoteActivity.reconcile(selectedID: currentID)
        #endif
        NotificationCenter.default.addObserver(forName: CloudSettings.didChange, object: nil, queue: .main) { [weak self] note in
            let keys = note.userInfo?["keys"] as? [String] ?? []
            MainActor.assumeIsolated { self?.settingsChanged(keys) }
        }
        CloudSettings.start()
        if let current {
            activate(current)
        }
    }

    // MARK: Sync

    private func settingsChanged(_ keys: [String]) {
        if keys.contains(CloudSettings.devices) { adoptSharedDevices() }
        if keys.contains(CloudSettings.appChoices) { appChoices = Self.loadAppChoices() }
        jellyfin.settingsChanged(keys)
    }

    /// Takes the TV list from the user's other devices, keeping this device's pairing for each TV.
    private func adoptSharedDevices() {
        guard let shared = DeviceStore.loadShared() else { return }
        let mine = devices
        let previous = current
        devices = TVDeviceSync.merge(shared, preserving: mine, modes: remoteModes,
                                     selectedID: previous?.id, didReconcile: reconcileWatchTVs)
        DeviceStore.saveLocally(devices)
        guard let previous else { return }
        let matches = TVDeviceSync.previousDevices(for: shared, from: mine)
        let sameHardware = devices.filter { $0.brand == previous.brand && previous.hardwareMatches($0) == true }
        let selected = devices.first(where: { matches[$0.id]?.id == previous.id })
            ?? (sameHardware.count == 1 ? sameHardware.first : nil)
        if let selected {
            if selected.id != previous.id || selected.token != previous.token || selected.isPaired != previous.isPaired {
                activate(selected, isRelocation: true)
            } else if let identity = selected.rokuIdentity, identity != previous.rokuIdentity {
                (driver as? RokuDriver)?.adoptSavedIdentity(identity)
            }
        } else {
            if current == nil { remoteModes.forget(previous.id) }
            clearSelection()
        }
    }

    // MARK: Devices

    func showsDiscoveredTV(_ device: TVDevice) -> Bool {
        !devices.contains { $0.id == device.id && $0.hardwareMatches(device) != false }
    }

    @discardableResult
    func select(_ device: TVDevice, replacing expected: TVDevice? = nil) -> Bool {
        var selected = device
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            let saved = devices[index]
            if saved.hardwareMatches(device) == false {
                guard let expected, expected.id == saved.id,
                      expected.hardwareMatches(saved) == true else { return false }
                if currentID == saved.id { clearSelection() }
                remoteModes.forget(saved.id)
                reconcileWatchTVs(TVDeviceChanges(removed: [saved.id]))
                devices.remove(at: index)
                selected = device.withoutCredentials
            } else {
                selected = saved
            }
        }
        if device.id != currentID { Haptics.selection() }
        #if os(iOS)
        remoteActivity.resume(device.id)
        #endif
        if !devices.contains(where: { $0.id == device.id }) {
            let originals = devices.filter { $0.brand == device.brand && $0.hardwareMatches(device) == true }
            if originals.count == 1, let original = originals.first,
               !devices.contains(where: { $0.host == device.host }) {
                move(original, to: selected)
                return true
            }
            devices.append(selected)
            DeviceStore.save(devices)
        }
        activate(selected)
        return true
    }

    func forget(_ device: TVDevice) {
        remoteModes.forget(device.id)
        reconcileWatchTVs(TVDeviceChanges(removed: [device.id]))
        devices.removeAll { $0.id == device.id }
        DeviceStore.save(devices)
        if device.id == currentID { clearSelection() }
    }

    private func clearSelection() {
        resetKeyboardPad()
        pairingFeedback.cancel()
        relocateTask?.cancel()
        relocateTask = nil
        isRelocating = false
        driver?.disconnect()
        driver = nil
        currentID = nil
        remoteControlMode = .standard
        #if os(iOS)
        remoteStyle = .standard
        startupTool = nil
        restoreKeyboardMode()
        remoteActivity.selectionChanged(to: nil)
        #endif
        DeviceStore.currentID = nil
        state = .idle
        installedApps = nil
    }

    private func activate(_ device: TVDevice, isRelocation: Bool = false) {
        let retainsRokuLaunchWarning = isRelocation && device.brand == .roku
            && (jellyfinRokuLaunchUnconfirmed || awaitingRokuJellyfinLaunchResult)
            && (driver as? RokuDriver)?.device.hardwareMatches(device) == true
        // An address change can also be a manual switch to another saved TV.
        // Only an existing session with this TV can keep its active tool and draft.
        let continuing = driver != nil && (isRelocation || currentID == device.id)
        if continuing {
            // A replacement driver cannot know which text field now has focus.
            resetLiveTyping()
        } else {
            resetKeyboardPad()
        }
        pairingFeedback.cancel()
        driver?.disconnect()
        relocateTask?.cancel()
        relocateTask = nil
        isRelocating = false
        relocationAttempted = false
        currentID = device.id
        if retainsRokuLaunchWarning { jellyfinRokuLaunchUnconfirmed = true }
        #if os(iOS)
        remoteActivity.selectionChanged(to: device.id)
        #endif
        DeviceStore.currentID = device.id
        installedApps = nil
        let driver = Self.makeDriver(device)
        driver.delegate = self
        self.driver = driver
        state = driver.state
        remoteModes.migrateLegacy(for: device.id)
        #if os(iOS)
        restoreKeyboardMode()
        startupTool = remoteModes.startupTool(for: device.id)
        remoteStyle = remoteModes.mode(for: device.id, available: availableRemoteModes)
        if !continuing || !availableRemoteModes.contains(remoteControlMode) {
            remoteControlMode = startupTool ?? remoteStyle
            // Two different TVs can open the same tool while it is hidden behind Watch.
            if !continuing, startupTool != nil { startupToolRevision += 1 }
        }
        #else
        remoteControlMode = remoteModes.mode(for: device.id, available: availableRemoteModes)
        #endif
        #if os(iOS)
        if isForeground && !isConnectionPaused {
            driver.connect()
            remoteActivity.ensureAutomatic(current)
        }
        #else
        driver.connect()
        #endif
    }

    private static func makeDriver(_ device: TVDevice) -> TVDriver {
        switch device.brand {
        case .androidTV: AndroidTVDriver(device: device)
        case .roku: RokuDriver(device: device)
        case .samsung: SamsungDriver(device: device)
        case .lg: LGDriver(device: device)
        }
    }

    // MARK: Connection

    var isConnectionPaused: Bool {
        #if os(iOS)
        return currentID != nil && remoteActivity.options.disconnectedDeviceID == currentID
        #else
        return false
        #endif
    }

    func reconnect(explicit: Bool = true) {
        guard let driver else { return }
        #if os(iOS)
        if explicit, let currentID { remoteActivity.resume(currentID) }
        guard !isConnectionPaused else { return }
        #endif
        switch state {
        case .connected, .connecting, .pairing: return
        default:
            relocationAttempted = false
            driver.connect()
        }
        #if os(iOS)
        if isForeground { remoteActivity.ensureAutomatic(current) }
        #endif
    }

    /// iOS kills sockets in the background without telling us, so the first press after
    /// returning would go into a dead connection. Drop it ourselves and reconnect on return.
    func sceneDidEnterBackground() {
        #if os(iOS)
        isForeground = false
        remoteActivity.sceneDidEnterBackground()
        #endif
        if case .pairing = state { return }
        pairingFeedback.cancel()
        driver?.disconnect()
    }

    func sceneDidBecomeActive() {
        #if os(iOS)
        isForeground = true
        remoteActivity.sceneDidBecomeActive(selectedID: currentID)
        remoteActivity.ensureAutomatic(current)
        #endif
        reconnect(explicit: false)
    }

    #if os(iOS)
    func expireRemoteActivityInBackground() async {
        #if DEBUG
        if DemoMode.isEnabled { return }
        #endif
        guard !isForeground else { return }
        await remoteActivity.expireInBackground()
    }

    private func handleRemoteActivityAction(_ event: RemoteActivityActionEvent) {
        guard event.deviceID == currentID else { return }
        remoteActivity.reloadOptions()
        if event.action == .disconnect { disconnectRemoteSession() }
        else { remoteActivity.dismiss() }
    }

    func disconnectRemoteSession() {
        guard let currentID else { return }
        remoteActivity.pauseConnection(currentID)
        // A pending local Play must not reconnect the TV after Stop.
        if let tv = current, tv.brand == .lg || tv.brand == .androidTV {
            if jellyfinOpen != nil { directLaunchID = nil }
            if jellyfin.destination(for: tv).targetsSelectedTV { jellyfin.cancelPlayback() }
        }
        relocateTask?.cancel()
        relocateTask = nil
        isRelocating = false
        discovery.stop()
        pairingFeedback.cancel()
        driver?.disconnect()
        state = .idle
    }

    func handleRemoteShortcut(_ url: URL) {
        guard remoteActivity.accepts(url, selectedID: currentID) else { return }
        // Pairing is an explicit flow and must not be hidden by an external link.
        if case .pairing = state { return }
        pendingRemoteShortcut = nil
        // The main Island tap resumes the existing page, mode and any open sheet.
        guard RemoteActivityLink.opensEyesFree(url) else {
            remoteActivity.noteInteraction()
            return
        }
        pendingRemoteShortcut = url
        let dismissing = showingDevices || showingKeyboard || showingApps || inputSheetTV != nil ||
            showingSettings || showingRemoteGuide || showingLibrarySetup
        showingDevices = false
        showingKeyboard = false
        showingApps = false
        inputPicker = nil
        showingSettings = false
        showingLibrarySetup = false
        showingRemoteGuide = false
        if !dismissing { presentPendingRemoteShortcut() }
    }
    #endif

    func presentPendingRemoteShortcut() {
        #if os(iOS)
        guard let url = pendingRemoteShortcut,
              !showingDevices, !showingKeyboard, !showingApps, inputPicker == nil,
              !showingSettings, !showingRemoteGuide, !showingLibrarySetup else { return }
        pendingRemoteShortcut = nil
        guard remoteActivity.accepts(url, selectedID: currentID) else { return }
        if case .pairing = state { return }
        remoteActivity.noteInteraction()
        UserDefaults.standard.set(0, forKey: "page")
        selectRemoteMode(.eyesFree)
        #endif
    }

    /// Wait for the full scan so a second TV with the same default name can be detected.
    private func relocate(_ device: TVDevice) {
        guard relocateTask == nil, !relocationAttempted else { return }
        relocationAttempted = true
        isRelocating = true
        relocateTask = Task {
            defer {
                if !Task.isCancelled {
                    isRelocating = false
                    relocateTask = nil
                }
            }
            if !discovery.isScanning { discovery.start() }
            repeat {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard currentID == device.id, case .failed = state else { return }
            } while discovery.isScanning
            if let current, let found = discovery.completedResults,
               let match = TVDeviceSync.relocation(of: current, from: devices, to: found.map(\.device)) {
                move(current, to: match)
            }
        }
    }

    private func move(_ device: TVDevice, to match: TVDevice) {
        guard let recovered = TVDeviceSync.recover(device, at: match, saved: devices,
                                                   discovered: discovery.completedResults?.map(\.device) ?? [], modes: remoteModes,
                                                   didReconcile: reconcileWatchTVs),
              let moved = recovered.first(where: { $0.id == match.id }) else { return }
        devices = recovered
        DeviceStore.save(devices)
        activate(moved, isRelocation: currentID == device.id)
    }

    /// Explicit user action — this is the only path that puts something on the TV screen.
    func startPairing() {
        guard let driver else { return }
        #if os(iOS)
        if let currentID { remoteActivity.resume(currentID) }
        #endif
        pairingFeedback.start()
        driver.pair()
    }

    func submitPairingCode(_ code: String) {
        guard let driver else { return }
        let previousState = driver.state
        driver.submitPairingCode(code)
        // A repeated local rejection can leave the driver's error state unchanged.
        if previousState == driver.state, case .pairing(.enterCode(_, .some)) = driver.state,
           let outcome = pairingFeedback.receive(driver.state) {
            Haptics.outcome(outcome)
        }
    }

    func cancelPairing() {
        pairingFeedback.cancel()
        driver?.disconnect()
        driver?.connect()
    }

    // MARK: Commands

    #if DEBUG
    private(set) var demoInputCount = 0
    private(set) var demoLastInput = "None"
    private(set) var demoInputHistory: [String] = []

    private func recordDemoInput(_ key: RemoteKey) {
        recordDemoInput(key.accessibilityName)
    }

    private func recordDemoInput(_ input: String) {
        guard DemoMode.isEnabled else { return }
        demoInputCount += 1
        demoLastInput = input
        if UserDefaults.standard.bool(forKey: "demoInputHistory") {
            demoInputHistory.append(input)
        }
    }
    #endif

    func press(_ key: RemoteKey) {
        if key == .search, current?.brand == .lg { resetLiveTyping() }
        if isConnectionPaused { reconnect() }
        #if os(iOS)
        remoteActivity.noteInteraction()
        #endif
        #if DEBUG
        recordDemoInput(key)
        #endif
        driver?.send(key)
    }

    func pressInteractively(_ key: RemoteKey, request: RemoteInputRequest) async {
        // The Duo sheet has its own Volume buttons. A hold from the covered remote fails canDispatch.
        let sheetVolume = inputPicker == .sheet && request.isRepeat && request.requiresCurrentConnection &&
            (key == .volumeUp || key == .volumeDown)
        guard inputPicker == nil || sheetVolume, state == .connected, request.canDispatch else { return }
        #if os(iOS)
        remoteActivity.noteInteraction()
        #endif
        #if DEBUG
        recordDemoInput(key)
        #endif
        await driver?.sendInteractive(key, request: request)
    }

    func supports(_ key: RemoteKey) -> Bool { driver?.supports(key) ?? true }

    var canShowInputs: Bool {
        guard let current, current.brand == .lg, current.hasCredentials else { return false }
        switch state {
        case .unpaired, .pairing: return false
        default: return true
        }
    }

    func showInputs(in location: InputPickerLocation) {
        guard canShowInputs, remoteCommandsAvailable else { return }
        // Cancel presses waiting for the pointer socket before the picker can switch sources.
        for press in pendingCursorPresses { press.cancel() }
        (driver as? LGDriver)?.cancelPendingInput()
        if !state.isConnected { reconnect() }
        if canShowInputs { inputPicker = location }
    }

    func closeInputs(in location: InputPickerLocation) {
        if inputPicker == location { inputPicker = nil }
    }

    func retryInputConnection(in session: UUID) {
        guard session == inputSessionID, inputPicker != nil, canShowInputs else { return }
        // Reuse a responsive connection for an empty list or an explicit refusal.
        if state.isConnected, (driver as? LGDriver)?.inputListTimedOut != true { return }
        if state == .connecting || state.isConnected { driver?.disconnect() }
        reconnect()
    }

    // A port ID such as HDMI_1 can belong to many TVs. Discard the list on reconnect.
    private(set) var inputSessionID = UUID()

    private func inputProvider(for session: UUID) -> TVInputProvider? {
        guard session == inputSessionID, current?.brand == .lg, driver?.device.id == currentID,
              state.isConnected, !isConnectionPaused, !Task.isCancelled else { return nil }
        return driver as? TVInputProvider
    }

    func externalInputs(in session: UUID) async -> [TVInput]? {
        let inputs = await inputProvider(for: session)?.externalInputs()
        return session == inputSessionID ? inputs : nil
    }

    func switchInput(to input: TVInput, in session: UUID) async -> TVInputSwitchResult {
        guard let provider = inputProvider(for: session) else { return .rejected }
        // Once dispatched, the TV can change focus even if the acknowledgement is lost.
        resetLiveTyping()
        directLaunchID = nil
        jellyfin.supersedePlayback(on: provider.device)
        plex.supersedePlayback(on: provider.device)
        #if os(iOS)
        remoteActivity.noteInteraction()
        #endif
        let result = await provider.switchInput(to: input)
        guard session == inputSessionID, !Task.isCancelled else { return .unconfirmed }
        return result
    }

    #if os(iOS)
    var keyboardNavigationUsesSeparateTransport: Bool { driver is LGDriver }
    #endif

    func dispatchKeyboardInput(_ command: LiveKeyboardCommand) {
        switch command {
        case let .insert(text): type(text)
        case .delete: typeDelete()
        case .submit: typeReturn()
        case .clear: typeClear()
        case let .press(key): press(key)
        }
    }

    #if os(iOS)
    func sendKeyboardNavigation(_ key: RemoteKey, request: RemoteInputRequest) async -> Bool {
        guard remoteCommandsAvailable, !isConnectionPaused, let driver = driver as? LGDriver else { return false }
        if key == .search { resetLiveTyping() }
        guard await driver.sendKeyboardNavigation(key, request: request), self.driver === driver,
              remoteCommandsAvailable, !isConnectionPaused else { return false }
        remoteActivity.noteInteraction()
        return true
    }
    #endif

    @ObservationIgnored private var pendingCursorPresses: [RemoteInputRequest] = []

    func sendCursor(_ command: CursorCommand, request: RemoteInputRequest) async -> Bool {
        guard remoteInputAvailable, !isConnectionPaused, !request.isCancelled, !Task.isCancelled,
              let driver, driver.supportsCursor, navigationStyle == .cursor else { return false }
        if !command.isContinuous { pendingCursorPresses.append(request) }
        defer {
            if !command.isContinuous { pendingCursorPresses.removeAll { $0 === request } }
        }
        let sent = await driver.sendCursor(command, request: request)
        guard self.driver === driver, !request.isCancelled, !Task.isCancelled,
              remoteInputAvailable, navigationStyle == .cursor else { return false }
        #if os(iOS)
        if sent { remoteActivity.noteInteraction() }
        #endif
        return sent
    }

    @discardableResult
    func sendText(_ text: String) -> Bool {
        if isConnectionPaused { reconnect() }
        #if os(iOS)
        remoteActivity.noteInteraction()
        #endif
        return driver?.sendText(text) == true
    }

    // MARK: Keyboard pad

    func showKeyboard(continuingPadEditing: Bool = false) {
        keyboardSheetContinuesPadEditing = continuingPadEditing
        showingKeyboard = true
    }

    func transferKeyboardToInlineEditor() {
        guard showingKeyboard, keyboardSheetContinuesPadEditing else { return }
        keyboardSheetContinuesPadEditing = false
        showingKeyboard = false
    }

    func showKeyboardShortcut() {
        #if os(iOS)
        showKeyboard(continuingPadEditing: remoteControlMode == .keyboard || !typesLive)
        #else
        showKeyboard()
        #endif
    }

    // A native editor may still publish a final edit as focus moves. Bind it only to the draft.
    // Live text tracks accepted characters for Clear and must never become a sendable draft.
    var keyboardDraft = ""
    private var liveText = ""
    var typed: String {
        get { typesLive ? liveText : keyboardDraft }
        set {
            if typesLive { liveText = newValue }
            else { keyboardDraft = newValue }
        }
    }
    @ObservationIgnored private var pendingTypeDelete: RemoteInputRequest?

    #if os(iOS)
    var typesLive: Bool { keyboardInputMode == .live }
    #else
    var typesLive: Bool { driver?.typesLive ?? true }
    #endif
    var canSendTVDelete: Bool { !isConnectionPaused && supports(.backspace) }
    var canClearTypedText: Bool { !typesLive || canSendKeyboardPadText }
    var canReturnOnTV: Bool { typesLive && canSendKeyboardPadText && supports(.enter) }

    var canSendKeyboardPadText: Bool { state == .connected && !isConnectionPaused }

    func submitKeyboardDraft(_ text: String) -> Bool {
        guard canSendKeyboardPadText else {
            reconnect()
            return false
        }
        return !text.isEmpty && sendText(text)
    }

    /// Count accepted keyboard-pad text for Clear. Quick keyboard submissions have their own draft.
    func submitKeyboardPadText(_ text: String) -> Bool {
        guard submitKeyboardDraft(text) else { return false }
        cancelPendingTypeDelete()
        typed = typesLive ? typed + text : ""
        #if DEBUG
        recordDemoInput(text)
        #endif
        return true
    }

    /// Live keys count toward Clear once the driver accepts them. Buffered keyboards edit a local draft.
    func type(_ text: String) {
        guard !text.isEmpty else { return }
        cancelPendingTypeDelete()
        guard !typesLive || sendText(text) else { return }
        typed += text
        #if DEBUG
        recordDemoInput(text)
        #endif
    }

    func typeDelete() {
        guard !typesLive || canSendTVDelete else { return }
        cancelPendingTypeDelete()
        if !typed.isEmpty { typed.removeLast() }
        if typesLive { press(.backspace) }
    }

    func repeatTypeDelete(request: RemoteInputRequest, fromKeyboardSheet: Bool = false) async {
        guard (remoteCommandsAvailable || (fromKeyboardSheet && showingKeyboard)), request.canDispatch else {
            request.cancel()
            return
        }
        guard typesLive else {
            guard !typed.isEmpty else { return }
            typeDelete()
            request.onDispatch?()
            return
        }
        guard canSendTVDelete else {
            request.cancel()
            return
        }
        guard pendingTypeDelete == nil, state == .connected else { return }
        pendingTypeDelete = request
        let onRepeatDispatch = request.onDispatch
        request.onDispatch = { [weak self, weak request] in
            guard let self, let request, self.pendingTypeDelete === request else { return }
            self.pendingTypeDelete = nil
            if !self.typed.isEmpty { self.typed.removeLast() }
            onRepeatDispatch?()
        }
        defer {
            request.onDispatch = onRepeatDispatch
            if pendingTypeDelete === request { pendingTypeDelete = nil }
        }
        await pressInteractively(.backspace, request: request)
    }

    private func cancelPendingTypeDelete() {
        // A deliberate edit takes precedence over a repeat that is still waiting.
        pendingTypeDelete?.cancel()
        pendingTypeDelete = nil
    }

    private func resetLiveTyping() {
        cancelPendingTypeDelete()
        liveText = ""
    }

    private func resetKeyboardPad() {
        resetLiveTyping()
        keyboardDraft = ""
        transferKeyboardToInlineEditor()
    }

    /// Deletes what's been typed since the last Return.
    func typeClear() {
        guard canClearTypedText else { return }
        cancelPendingTypeDelete()
        if typesLive {
            for _ in typed { press(.backspace) }
        }
        typed = ""
    }

    func typeReturn() {
        cancelPendingTypeDelete()
        if typesLive {
            press(.enter)
        } else if !typed.isEmpty && !sendText(typed) {
            return
        }
        typed = ""
    }

    private func configureWatchPlayback() {
        jellyfin.onPlaybackRequest = { [weak self] localTV in
            guard let self else { return nil }
            plex.cancelPlayback()
            if let localTV, localTV.id == currentID, let id = directLaunchID,
               let jellyfinOpen, ContinuousClock.now < jellyfinOpen.joinUntil {
                return { [weak self] in
                    await self?.waitForJellyfinOpen(id)
                }
            }
            directLaunchID = nil
            return nil
        }
        plex.onPlaybackRequest = { [weak self] _ in
            self?.directLaunchID = nil
            self?.jellyfin.cancelPlayback()
            return nil
        }
    }

    private func waitForJellyfinOpen(_ id: UUID) async -> ContinuousClock.Instant? {
        let clock = ContinuousClock()
        while directLaunchID == id, let jellyfinOpen, jellyfinOpen.dispatchedAt == nil,
              clock.now < jellyfinOpen.dispatchDeadline {
            do { try await clock.sleep(until: min(jellyfinOpen.dispatchDeadline, clock.now + .milliseconds(50))) }
            catch { return nil }
        }
        guard !Task.isCancelled, directLaunchID == id else { return nil }
        return jellyfinOpen?.dispatchedAt
    }

    @discardableResult
    func openJellyfinOnTV() -> Bool {
        guard let tv = current, let app = CatalogApp.jellyfin?.tvApp(for: tv.brand) else { return false }
        return launch(app, expiresWhileQueued: true)
    }

    /// Returns false when there's no paired TV to send it to.
    @discardableResult
    func launch(_ app: TVApp) -> Bool {
        launch(app, expiresWhileQueued: false)
    }

    private func launch(_ app: TVApp, expiresWhileQueued: Bool) -> Bool {
        guard let tv = current else { return false }
        let opensJellyfin = app.launchID == CatalogApp.jellyfin?.launchID(for: tv.brand)
        if tv.brand == .roku, opensJellyfin {
            jellyfin.supersedePlayback(on: tv)
            plex.supersedePlayback(on: tv)
            let queued = launchDirectly(app) { [weak self] accepted in
                self?.awaitingRokuJellyfinLaunchResult = false
                self?.jellyfinRokuLaunchUnconfirmed = !accepted
            }
            awaitingRokuJellyfinLaunchResult = queued
            if !queued { jellyfinRokuLaunchUnconfirmed = true }
            return queued
        }
        jellyfin.cancelPlayback()
        plex.cancelPlayback()
        let open = opensJellyfin ? JellyfinOpen(dispatchDeadline: ContinuousClock.now + .seconds(JellyfinAPI.requestTimeout),
                                               expiresWhileQueued: expiresWhileQueued) : nil
        return launchDirectly(app, jellyfinOpen: open)
    }

    private func launchDirectly(_ app: TVApp, jellyfinOpen open: JellyfinOpen? = nil,
                                onRokuResult: @escaping @MainActor (Bool) -> Void = { _ in }) -> Bool {
        let id = UUID()
        directLaunchID = id
        jellyfinOpen = open
        let accepted = launch(TVAppLaunch(app: app, isCurrent: { [weak self] in
            self?.directLaunchID == id && open?.hasExpired != true
        }, onDispatch: { [weak self] in
            self?.jellyfinOpen?.dispatchedAt = .now
            self?.recordRecentApp(app.id)
        }, onRokuResult: onRokuResult))
        if !accepted { directLaunchID = nil }
        return accepted
    }

    @discardableResult
    func launch(_ request: TVAppLaunch) -> Bool {
        guard request.isCurrent(), let driver, current?.hasCredentials == true else { return false }
        if isConnectionPaused { reconnect() }
        #if os(iOS)
        remoteActivity.noteInteraction()
        #endif
        driver.launch(request)
        return true
    }

    private var reportedApps: [TVApp]? {
        guard let installedApps, !installedApps.isEmpty else { return nil }
        return installedApps
    }

    var showsSuggestedApps: Bool { current != nil && reportedApps == nil }

    var allApps: [(app: TVApp, style: CatalogApp?)] {
        guard let brand = current?.brand else { return [] }
        if let reportedApps {
            return reportedApps.map { ($0, CatalogApp.match(name: $0.name)) }
        }
        return CatalogApp.all.compactMap { c in c.tvApp(for: brand).map { ($0, Optional(c)) } }
    }

    // MARK: Watch page apps

    // Keep only dispatched launch IDs for the current session and TV, never sync history.
    private var recentAppIDs: [String] = []

    private func recordRecentApp(_ id: String) {
        recentAppIDs = [id] + recentAppIDs.filter { $0 != id }.prefix(3)
    }

    func removeRecentApp(_ id: String) {
        recentAppIDs.removeAll { $0 == id }
    }

    var recentApps: [(app: TVApp, style: CatalogApp?)] {
        let catalog = allApps
        // Re-evaluate membership when the user changes their favorites.
        return recentAppIDs.compactMap { id in catalog.first { $0.app.id == id } }
            .filter { !isShown($0.app) }
    }

    private static let defaultAppIDs: Set<String> = ["youtube", "netflix", "prime", "disney", "appletv", "jellyfin"]

    /// Explicit choices only; missing entries follow the defaults without writing them to storage.
    private var appChoices: [String: Bool] = loadAppChoices() {
        didSet { CloudSettings.set(appChoices, forKey: CloudSettings.appChoices) }
    }

    private static func loadAppChoices() -> [String: Bool] {
        UserDefaults.standard.dictionary(forKey: CloudSettings.appChoices) as? [String: Bool] ?? [:]
    }

    func isShown(_ app: TVApp) -> Bool {
        if let choice = appChoices[app.name.lowercased()] { return choice }
        guard let brand = current?.brand else { return false }
        return CatalogApp.all.contains { catalog in
            Self.defaultAppIDs.contains(catalog.id)
                && (catalog.launchID(for: brand) == app.launchID
                    || app.name.caseInsensitiveCompare(catalog.name) == .orderedSame)
        }
    }

    func setShown(_ app: TVApp, _ shown: Bool) {
        appChoices[app.name.lowercased()] = shown
    }

    var watchApps: [(app: TVApp, style: CatalogApp?)] {
        allApps.filter { isShown($0.app) }
    }

    func refreshApps() async {
        guard let driver, let apps = await driver.installedApps(),
              driver === self.driver else { return }
        installedApps = apps
    }

    // MARK: TVDriverDelegate

    func driver(_ driver: TVDriver, didChangeState state: ConnectionState) {
        guard driver === self.driver else { return }
        guard !isConnectionPaused else { self.state = .idle; return }
        if self.state != state, let outcome = pairingFeedback.receive(state) {
            Haptics.outcome(outcome)
        }
        self.state = state
        if case .failed = state, let current {
            relocate(current)
        }
        if state == .connected, installedApps == nil {
            Task { await refreshApps() }
        }
    }

    func driver(_ driver: TVDriver, didUpdateDevice device: TVDevice) {
        guard driver === self.driver, let i = devices.firstIndex(where: { $0.id == device.id }) else { return }
        let saved = devices[i]
        if saved.hardwareMatches(device) == false {
            clearSelection()
            return
        }
        var updated = device
        updated.macAddress = TVDevice.normalizedMACAddress(device.macAddress) ?? TVDevice.normalizedMACAddress(saved.macAddress)
        updated.rokuIdentity = device.rokuIdentity?.preservingMissingFields(from: saved.rokuIdentity) ?? saved.rokuIdentity
        devices[i] = updated
        DeviceStore.save(devices)
    }

    func driver(_ driver: TVDriver, didReportForegroundAppPackage package: String?) {
        guard driver === self.driver else { return }
        reportedForegroundApp = switch package {
        case "com.google.android.youtube.tv": "YouTube"
        case "com.netflix.ninja": "Netflix"
        case let package?: CatalogApp.all.first { $0.androidLink == "market://launch?id=\(package)" }?.name
        case nil: nil
        }
    }
}
