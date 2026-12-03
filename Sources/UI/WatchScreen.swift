import SwiftUI

extension EnvironmentValues {
    @Entry var watchPath: Binding<[WatchLibraryRoute]> = .constant([])
    @Entry var watchBrowserIsActive = true
}

extension AppModel {
    var watchLibraries: [WatchLibraryStore] { [jellyfin, plex].filter(\.isReady) }

    var watchPlayingLibraries: [WatchLibraryStore] {
        watchLibraries.filter { $0.playbackSession(for: current)?.nowPlaying != nil }
    }

    func watchPlaybackLibrary(preferred: WatchProvider, includeFeedback: Bool = true) -> WatchLibraryStore? {
        let libraries = watchLibraries
        if includeFeedback, let responding = libraries.first(where: { $0.playStatus.showsFeedback }) { return responding }
        let playing = watchPlayingLibraries
        return playing.first { $0.provider == watchPlaybackProvider }
            ?? playing.first { $0.provider == preferred }
            ?? playing.first
            ?? libraries.first { $0.provider == preferred }
            ?? libraries.first
    }
}

/// The second page: things to watch from media servers and TV apps.
struct WatchScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.watchPath) private var watchPath
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(WatchScreen.providerKey) private var provider = WatchProvider.jellyfin
    static let providerKey = "watch.browseProvider"

    var isActive = true
    var playbackInRemotePane = false
    var openApps: (() -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let split = !playbackInRemotePane && !dynamicTypeSize.isAccessibilitySize
                && width >= 760 && !model.watchLibraries.isEmpty
            let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                browser
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !split {
                        WatchPlaybackDock(placement: .feedback)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.watchBrowserIsActive, isActive)
                if !playbackInRemotePane {
                    if split {
                        ScrollView { WatchPlaybackDock(placement: .sidebar) }
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(width: min(340, width * 0.34))
                            .padding(.trailing, 20)
                            .padding(.top, 8)
                    } else {
                        WatchPlaybackDock(placement: .compact)
                    }
                }
            }
            .frame(maxWidth: 1080, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .background {
            if isActive && scenePhase == .active {
                ForEach(model.watchLibraries, id: \.provider) { library in
                    WatchLibraryRefresh(library: library)
                }
            }
        }
    }

    private var browser: some View {
        let routes = watchPath.wrappedValue
        return ZStack {
            home
                .opacity(routes.isEmpty ? 1 : 0)
                .allowsHitTesting(routes.isEmpty)
                .accessibilityHidden(!routes.isEmpty)
            ForEach(routes.indices, id: \.self) { index in
                let isCurrent = index == routes.count - 1
                WatchLibraryPage(route: routes[index]) { watchPath.wrappedValue.removeLast() }
                    .id(routes[index])
                    .opacity(isCurrent ? 1 : 0)
                    .allowsHitTesting(isCurrent)
                    .accessibilityHidden(!isCurrent)
            }
        }
    }

    private var home: some View {
        let libraries = model.watchLibraries
        let library = libraries.first { $0.provider == provider } ?? libraries.first
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if libraries.count > 1, let library {
                    Picker("Media servers", selection: Binding(get: { library.provider }, set: { provider = $0 })) {
                        ForEach(libraries, id: \.provider) { library in
                            Text(library.provider.name).tag(library.provider)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("watchBrowseProvider")
                }
                if let library, !library.pins.isEmpty {
                    WatchPinnedGrid().environment(library)
                }
                apps
                if let library {
                    WatchLibraryRows()
                        .environment(library)
                        .id(library.provider)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
    }

    private var header: some View {
        HStack {
            Text("Watch").font(.system(size: 28, weight: .bold, design: .rounded))
            Spacer()
            SettingsButton()
        }
        .frame(height: 48)
    }

    @ViewBuilder private var apps: some View {
        if model.current != nil {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(String(localized: "Apps"))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                    ForEach(model.watchApps, id: \.app.id) { entry in
                        AppTile(app: entry.app, style: entry.style, height: 56) { model.launch(entry.app) }
                    }
                    Button {
                        if let openApps { openApps() }
                        else { model.showingApps = true }
                    } label: {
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
                }
            }
        }
    }
}

/// The browser can push a grid or show while the playback view continues to get updates.
private struct WatchLibraryRefresh: View {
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
                await library.pollWatchSessions()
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
