import SwiftUI

// The same library page can move between the main window and a companion pane.
struct WatchBrowserState {
    var queries: [WatchLibraryRoute: String] = [:]
    var focusedSearch: WatchLibraryRoute?
    var selectedSeasons: [WatchLibraryRoute: String] = [:]
}

enum WatchPlaybackSheet: Hashable, Identifiable {
    case controls, players, destination(WatchProvider)
    var id: Self { self }
}

extension EnvironmentValues {
    @Entry var watchPlaybackSheet: Binding<WatchPlaybackSheet?> = .constant(nil)
    @Entry var watchBrowser: Binding<WatchBrowserState> = .constant(WatchBrowserState())
    @Entry var watchPath: Binding<[WatchLibraryRoute]> = .constant([])
    @Entry var watchBrowserIsActive = true
    @Entry var compactWatchSearch = false
    @Entry var watchJellyfinPlaybackGuidance: WatchLibraryStore.JellyfinPlaybackGuidance? = nil
}

extension AppModel {
    var showsWatchPlaybackDock: Bool {
        guard let library = watchPlaybackLibrary else { return false }
        #if os(iOS)
        return library.playbackPresentation(for: current) != nil || library.isUpdatingPlayback(for: current)
        #else
        return true
        #endif
    }

    func selectWatchControls(_ library: WatchLibraryStore) {
        watchPlaybackProvider = library.provider
    }

    func selectWatchPlayback(_ library: WatchLibraryStore, player: WatchPlayer?) {
        for other in watchLibraries where other !== library { other.cancelPlayback() }
        library.choose(player, for: current)
        watchPlaybackProvider = library.provider
    }
}

enum LibrarySetupField: Hashable {
    case jellyfinAddress, username, password, plexAddress, token
}

extension View {
    @ViewBuilder
    func librarySetupField(_ field: LibrarySetupField, focus: FocusState<LibrarySetupField?>.Binding?) -> some View {
        if let focus {
            focused(focus, equals: field).id(field)
        } else {
            self
        }
    }
}

#if os(iOS)
struct WatchLibrarySetupSheet: View {
    @FocusState private var focusedField: LibrarySetupField?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    JellyfinSettingsSection(setupFocus: $focusedField)
                    PlexSettingsSection(setupFocus: $focusedField)
                }
                // A rotation can shrink the form without a new focus event.
                .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                    if let focusedField { proxy.scrollTo(focusedField, anchor: .top) }
                }
            }
            .navigationTitle("Media servers")
            .duoVolumeToolbar()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
#endif

/// The second page: things to watch from media servers and TV apps.
struct WatchScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.watchPath) private var watchPath
    @Environment(\.watchBrowser) private var watchBrowser
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.watchPlaybackSheet) private var playbackSheet
    @AppStorage(WatchProvider.browsePreferenceKey) private var provider = WatchProvider.jellyfin

    var isActive = true
    var playbackInRemotePane = false
    var inCompanionPane = false
    var showsSettings = true
    var compactLibrarySetup = false
    var openApps: (() -> Void)?
    var closeInHeader = false
    var expansion: Binding<Bool>?
    var returnToRemote: (() -> Void)?

    private var expanded: Bool { expansion?.wrappedValue == true }

    private struct PlexPoll: Equatable {
        let playerID: String
        let credentialRevision: Int
        let selectionRevision: Int
        let tvID: String?
    }

    private var plexPoll: PlexPoll? {
        guard isActive, scenePhase == .active, model.watchPlaybackLibrary?.provider == .plex,
              let player = model.plex.target(for: model.current) else { return nil }
        return PlexPoll(playerID: player.id, credentialRevision: model.plex.credentialRevision,
                        selectionRevision: model.plex.plexSelectionRevision, tvID: model.currentID)
    }

    var body: some View {
        let poll = plexPoll
        GeometryReader { geometry in
            let width = geometry.size.width
            let split = !playbackInRemotePane && !dynamicTypeSize.isAccessibilitySize
                && width >= 760 && model.showsWatchPlaybackDock
            // Leave room for the library header, search field and a complete result
            // above the keyboard. Switch to rows before hiding the mini player.
            let searching = inCompanionPane && watchBrowser.wrappedValue.focusedSearch != nil
            let hasMiniPlayer = !playbackInRemotePane && !split && model.showsWatchPlaybackDock
            let compactSearch = searching && geometry.size.height < (hasMiniPlayer ? 400 : 320)
            let hideMiniPlayer = searching && geometry.size.height < 280
            let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                browser
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.watchBrowserIsActive, isActive)
                    .environment(\.compactWatchSearch, compactSearch)
                if !playbackInRemotePane {
                    if split {
                        ScrollView { WatchPlaybackDock(placement: .sidebar) }
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(width: min(340, width * 0.34))
                            .padding(.trailing, 20)
                            .padding(.top, 8)
                    } else if !hideMiniPlayer {
                        WatchPlaybackDock(placement: .compact)
                    }
                }
            }
            .frame(maxWidth: expanded ? .infinity : 1080, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
        }
        #if os(iOS)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !closeInHeader, isActive, let returnToRemote {
                Button {
                    Haptics.selection()
                    returnToRemote()
                } label: {
                    Label("Remote", systemImage: "av.remote")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.label)
                        .padding(.horizontal, 24)
                        .frame(minHeight: 44)
                        .background(KeySurface(shape: Capsule()))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("1", modifiers: .command)
                .accessibilityIdentifier("watchReturnToRemote")
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
            }
        }
        #endif
        .background(Theme.background.ignoresSafeArea())
        .background {
            if isActive && scenePhase == .active {
                ForEach(model.watchLibraries, id: \.provider) { library in
                    WatchLibraryRefresh(library: library)
                }
            }
        }
        .task(id: poll) {
            if let poll, !Task.isCancelled {
                await model.plex.refreshPlexPlayback(on: poll.playerID) { plexPoll == poll }
            }
        }
    }

    private var browser: some View {
        let routes = watchPath.wrappedValue
        return ZStack {
            // Keep controls on covered pages out of the current page's accessibility hierarchy.
            home
                .accessibilityElement(children: .contain)
                .opacity(routes.isEmpty ? 1 : 0)
                .allowsHitTesting(routes.isEmpty)
                .accessibilityHidden(!routes.isEmpty)
            ForEach(routes.indices, id: \.self) { index in
                let isCurrent = index == routes.count - 1
                WatchLibraryPage(route: routes[index], isCurrent: isCurrent, goBack: goBack) {
                    headerActions
                }
                .id(routes[index])
                .accessibilityElement(children: .contain)
                .opacity(isCurrent ? 1 : 0)
                .allowsHitTesting(isCurrent)
                .accessibilityHidden(!isCurrent)
            }
        }
        .accessibilityAction(.escape, goBack)
        #if os(iOS)
        .overlay(alignment: .leading) {
            if inCompanionPane && !routes.isEmpty {
                WatchBackSwipeZone(goBack: goBack)
            }
        }
        #endif
    }

    private func goBack() {
        if !watchPath.wrappedValue.isEmpty { watchPath.wrappedValue.removeLast() }
    }

    private var homeLibrary: WatchLibraryStore? {
        let libraries = model.watchLibraries
        return libraries.first { $0.provider == provider } ?? libraries.first
    }

    // Play uses the open library's saved receiver, even when Now Playing controls another server.
    private var destinationLibrary: WatchLibraryStore? {
        guard let route = watchPath.wrappedValue.last else { return homeLibrary }
        return model.watchLibraries.first { $0.provider == route.provider && $0.server == route.server }
    }

    private var home: some View {
        let libraries = model.watchLibraries
        let library = homeLibrary
        let playbackGuidance = library?.jellyfinPlaybackGuidance(for: model.current)
        return VStack(spacing: 0) {
            #if os(iOS)
            // Offscreen pages stay mounted for scroll restoration. Only expose the current header.
            if isActive && watchPath.wrappedValue.isEmpty {
                header
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .frame(maxWidth: expanded ? .infinity : 640)
            }
            #endif
            ScrollView {
                VStack(alignment: .leading, spacing: compactLibrarySetup ? 10 : 24) {
                    #if os(macOS)
                    header
                    #endif
                    if libraries.count > 1, let library {
                        Picker("Media servers", selection: Binding(get: { library.provider }, set: { provider = $0 })) {
                            ForEach(libraries, id: \.provider) { library in
                                Text(library.provider.name).tag(library.provider)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("watchBrowseProvider")
                    }
                    if let library {
                        WatchJellyfinPlaybackActions(guidance: playbackGuidance).environment(library)
                    }
                    if let library, !library.pins.isEmpty {
                        WatchPinnedGrid().environment(library)
                    }
                    if let library {
                        WatchLibraryRows()
                            .environment(library)
                            .id(library.provider)
                    }
                    apps
                    #if os(iOS)
                    if library == nil && !compactLibrarySetup { librarySetup }
                    #endif
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 20)
                .frame(maxWidth: expanded ? .infinity : 640)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.background)
        .environment(\.watchJellyfinPlaybackGuidance, playbackGuidance)
    }

    private var header: some View {
        HStack(spacing: expansion != nil && !expanded ? 4 : 8) {
            Text("Watch").font(.system(size: 28, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Spacer(minLength: 0)
            #if os(iOS)
            if compactLibrarySetup && model.watchLibraries.isEmpty { librarySetup }
            #endif
            headerActions
        }
        .frame(height: 48)
    }

    @ViewBuilder private var headerActions: some View {
        #if os(iOS)
        if isActive, !model.showsWatchPlaybackDock, let library = destinationLibrary {
            Button {
                playbackSheet.wrappedValue = .destination(library.provider)
            } label: {
                headerIcon("tv")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Playback destination")
            .accessibilityValue(Text(verbatim: library.playbackTargetLabel(for: model.current)))
            .accessibilityIdentifier("watchPlaybackPlayerPicker")
        }
        #endif
        if watchPath.wrappedValue.isEmpty && showsSettings { SettingsButton() }
        #if os(iOS)
        if closeInHeader, isActive, let returnToRemote {
            if let expansion {
                BrowserWidthButton(expanded: expansion, expandTitle: "Expand Watch",
                                   collapseTitle: "Show Watch side by side")
                    .accessibilityIdentifier("watchToggleWidth")
            }
            ToolHeaderButton(symbol: "xmark", title: "Close Watch", action: returnToRemote)
                .keyboardShortcut("1", modifiers: .command)
                .accessibilityIdentifier("watchReturnToRemote")
        }
        #endif
    }

    #if os(iOS)
    private func headerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.label)
            .frame(width: 44, height: 44)
            .background(KeySurface(shape: Circle()))
    }

    private var librarySetup: some View {
        Button {
            model.showingLibrarySetup = true
        } label: {
            if compactLibrarySetup {
                Label("Set up library", systemImage: "film.stack")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            } else {
                HStack(spacing: 14) {
                    Image(systemName: "film.stack").font(.title2).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Set up a media library").font(.headline)
                        Text("Connect Jellyfin or Plex to continue watching movies and shows.")
                            .font(.subheadline).foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Theme.secondary)
                }
                .padding(16)
                .background(Theme.well, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watchLibrarySetup")
    }
    #endif

    @State private var favoriteCapacity = 0
    private static let tileWidth: CGFloat = 100
    private static let tileGap: CGFloat = 10

    private func favoriteColumns(count: Int) -> [GridItem] {
        // Use the fewest columns that preserve the row count, e.g. 3 + 3 instead of 5 + 1.
        if favoriteCapacity > 0, count > favoriteCapacity {
            let rows = (count + favoriteCapacity - 1) / favoriteCapacity
            let columns = (count + rows - 1) / rows
            return Array(repeating: GridItem(.flexible(), spacing: Self.tileGap), count: columns)
        }
        return [GridItem(.adaptive(minimum: Self.tileWidth), spacing: Self.tileGap)]
    }

    @ViewBuilder private var apps: some View {
        if model.current != nil {
            let favorites = model.watchApps
            VStack(alignment: .leading, spacing: 10) {
                #if os(iOS)
                HStack {
                    if !favorites.isEmpty { SectionTitle(String(localized: "Favorites")) }
                    Spacer()
                    Button {
                        if let openApps { openApps() }
                        else { model.showingApps = true }
                    } label: {
                        Label("All apps", systemImage: "square.grid.2x2.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                #else
                SectionTitle(String(localized: "Apps"))
                #endif
                LazyVGrid(columns: favoriteColumns(count: favorites.count), spacing: Self.tileGap) {
                    ForEach(favorites, id: \.app.id) { entry in
                        AppTile(app: entry.app, style: entry.style, height: 56) { model.launch(entry.app) }
                    }
                    #if os(macOS)
                    Button { model.showingApps = true } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "square.grid.2x2.fill").font(.system(size: 16, weight: .semibold))
                            Text("All apps").font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(Theme.label)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(KeySurface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
                    }
                    .buttonStyle(.plain)
                    #endif
                }
                #if os(iOS)
                .onGeometryChange(for: Int.self) { geometry in
                    max(1, Int((geometry.size.width + Self.tileGap) / (Self.tileWidth + Self.tileGap)))
                } action: { favoriteCapacity = $0 }
                #endif
            }
            #if os(iOS)
            let recent = model.recentApps
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(String(localized: "Recent apps"))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                        ForEach(recent, id: \.app.id) { entry in
                            AppTile(app: entry.app, style: entry.style, height: 56, isRecent: true) {
                                model.launch(entry.app)
                            }
                        }
                    }
                }
            }
            #endif
        }
    }
}

#if os(iOS)
struct WatchBackSwipeZone: View {
    @Environment(\.layoutDirection) private var layoutDirection
    let goBack: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 24)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 18).onEnded { drag in
                let horizontal = layoutDirection == .leftToRight ? drag.translation.width : -drag.translation.width
                if horizontal > 50 && horizontal > abs(drag.translation.height) { goBack() }
            })
            .padding(.vertical, 48)
            .accessibilityHidden(true)
    }
}
#endif

/// The browser can push a grid or show while the playback view continues to get updates.
private struct WatchLibraryRefresh: View {
    @Environment(AppModel.self) private var model
    let library: WatchLibraryStore

    private struct LoadID: Equatable {
        let server: WatchLibraryStore.Server?
        let revision: Int
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .task(id: LoadID(server: library.server, revision: library.credentialRevision)) {
                await library.refreshHome()
            }
            .task(id: LoadID(server: library.server, revision: library.credentialRevision)) {
                await library.pollWatchSessions {
                    guard library.provider == .plex, model.watchPlaybackLibrary === library else { return nil }
                    return library.target(for: model.current)?.id
                }
            }
    }
}

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .tracking(0.8)
            .foregroundStyle(Theme.secondary)
    }
}
