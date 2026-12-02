import SwiftUI

private extension WatchLibraryStore {
    var tint: Color {
        provider == .jellyfin ? Color(red: 0.42, green: 0.27, blue: 0.82) : Color(red: 0.9, green: 0.63, blue: 0.05)
    }
}

// MARK: - Settings (in the TV list)

struct JellyfinSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var manualURL = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        @Bindable var jellyfin = model.jellyfin
        Section {
            Toggle("Jellyfin", isOn: $jellyfin.isEnabled)
            if jellyfin.isEnabled { content(jellyfin) }
        } header: {
            Text("Media servers")
        } footer: {
            if !jellyfin.isEnabled {
                Text("Browse your Jellyfin library and play shows and movies on your TV's Jellyfin app.")
            }
        }
    }

    @ViewBuilder
    private func content(_ jellyfin: WatchLibraryStore) -> some View {
        if let server = jellyfin.server, jellyfin.isReady {
            LabeledContent(server.name, value: server.userName)
            Button("Sign out", role: .destructive) { jellyfin.signOut() }
        } else if let url = jellyfin.signingInTo {
            signIn(jellyfin, url: url)
        } else {
            ForEach(jellyfin.found) { found in
                Button {
                    jellyfin.signIn(to: found.url)
                } label: {
                    LabeledContent(found.name, value: found.url.host() ?? "")
                }
            }
            if jellyfin.isScanning {
                HStack { ProgressView().controlSize(.small); Text("Looking for servers…").foregroundStyle(.secondary) }
            } else if jellyfin.found.isEmpty {
                Text("No Jellyfin servers found on this network.").font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                TextField("Server address (e.g. 192.168.1.10:8096)", text: $manualURL)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                Button("Connect") {
                    if let url = Self.url(from: manualURL) { jellyfin.signIn(to: url) }
                }
                .disabled(Self.url(from: manualURL) == nil)
            }
            .onAppear { if jellyfin.found.isEmpty { jellyfin.scan() } }
        }
        if let error = jellyfin.signInError {
            Text(error).font(.footnote).foregroundStyle(Theme.power)
        }
    }

    @ViewBuilder
    private func signIn(_ jellyfin: WatchLibraryStore, url: URL) -> some View {
        if let code = jellyfin.quickConnectCode {
            VStack(alignment: .leading, spacing: 8) {
                Text("Quick Connect code").font(.footnote).foregroundStyle(.secondary)
                Text(code).font(.system(size: 34, weight: .bold, design: .monospaced)).textSelection(.enabled)
                Text("In a Jellyfin app you're already signed in to, open your profile → Quick Connect and enter this code.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            Button("Cancel") { jellyfin.cancelSignIn() }
        } else if jellyfin.passwordOnly {
            TextField("Username", text: $username)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            SecureField("Password", text: $password)
            Button("Sign in") { jellyfin.signIn(to: url, username: username, password: password) }
                .disabled(username.isEmpty)
            Button("Cancel") { jellyfin.cancelSignIn() }
        } else {
            HStack { ProgressView().controlSize(.small); Text("Connecting…").foregroundStyle(.secondary) }
        }
    }

    static func url(from text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        guard let url = URL(string: s), url.host() != nil else { return nil }
        if url.port == nil, url.scheme == "http", url.path().isEmpty || url.path() == "/" {
            return URL(string: "http://\(url.host()!):8096")
        }
        return url
    }
}

// MARK: - Rows on the remote

/// Continue watching and libraries for the connected media server.
struct WatchLibraryRows: View {
    @Environment(WatchLibraryStore.self) private var library
    @Environment(AppModel.self) private var model

    private struct LoadID: Equatable {
        let server: WatchLibraryStore.Server?
        let revision: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error = library.homeError ?? library.resumeError {
                Text(error).font(.footnote).foregroundStyle(Theme.secondary)
                Button("Try again") { Task { await library.refreshHome() } }
                    .buttonStyle(.borderless)
            }
            if !library.resume.isEmpty {
                row(String(localized: "Continue watching")) {
                    ForEach(library.resume) { item in
                        Button {
                            Haptics.tap()
                            library.play(item, resume: true, on: model.current, launch: model.launch(_:isCurrent:))
                        } label: {
                            Card(item: item, title: item.seriesName ?? item.name,
                                 subtitle: item.type == "Episode" ? item.label : nil, progress: item.progress)
                        }
                        .buttonStyle(PressScaleStyle())
                        .contextMenu {
                            Button("Play from the beginning", systemImage: "backward.end") {
                                library.play(item, resume: false, on: model.current, launch: model.launch(_:isCurrent:))
                            }
                            PinButton(item: item.pinTarget)
                        }
                    }
                }
            }
            if let server = library.server, !library.libraries.isEmpty {
                row(String(localized: "Libraries")) {
                    ForEach(library.libraries) { folder in
                        NavigationLink(value: WatchLibraryRoute(folder, on: server, provider: library.provider)) {
                            Card(item: folder, title: folder.name, subtitle: nil, progress: nil)
                        }
                        .buttonStyle(PressScaleStyle())
                        .contextMenu { PinButton(item: folder) }
                    }
                }
            }
            if !library.sessions.isEmpty || library.destination(for: model.current).selectedClient != nil {
                SessionPicker()
            }
        }
        .task(id: LoadID(server: library.server, revision: library.credentialRevision)) {
            await library.refreshHome()
            // Keep now playing and the session list current while the remote is on screen.
            while !Task.isCancelled {
                await library.refreshSessions()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) { content() }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
            }
            .padding(.horizontal, -20)
        }
    }
}

private struct WatchArtwork<Content: View, Placeholder: View>: View {
    @Environment(WatchLibraryStore.self) private var library
    @State private var plexImage: Image?
    let item: WatchItem
    let width: Int
    var wide = false
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        if library.provider == .plex {
            let request = Request(server: library.server, revision: library.credentialRevision, item: item)
            Group {
                if let plexImage { content(plexImage) }
                else { placeholder() }
            }
            .task(id: request) {
                plexImage = nil
                guard let api = library.api as? PlexAPI,
                      let data = try? await api.artwork(item, width: width, wide: wide),
                      !Task.isCancelled, library.server == request.server,
                      library.credentialRevision == request.revision else { return }
                #if os(macOS)
                plexImage = NSImage(data: data).map { Image(nsImage: $0) }
                #else
                plexImage = UIImage(data: data).map { Image(uiImage: $0) }
                #endif
            }
        } else {
            AsyncImage(url: (library.api as? JellyfinAPI)?.imageURL(item, width: width, wide: wide),
                       content: content, placeholder: placeholder)
        }
    }

    private struct Request: Equatable {
        let server: WatchLibraryStore.Server?
        let revision: Int
        let item: WatchItem
    }
}

/// A 16:9 picture with a title under it.
private struct Card: View {
    @Environment(WatchLibraryStore.self) private var library
    let item: WatchItem
    let title: String
    let subtitle: String?
    let progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            WatchArtwork(item: item, width: 400, wide: true) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Color.white.opacity(0.06)
                    Image(systemName: "film").foregroundStyle(Theme.secondary)
                }
            }
            .frame(width: 168, height: 94)
            .overlay(alignment: .bottom) {
                if let progress {
                    GeometryReader { g in
                        Capsule().fill(.white.opacity(0.25)).overlay(alignment: .leading) {
                            Capsule().fill(library.tint).frame(width: g.size.width * progress)
                        }
                    }
                    .frame(height: 4)
                    .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            .frame(width: 168, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

/// Pick a media player or return to the selected TV.
private struct SessionPicker: View {
    @Environment(WatchLibraryStore.self) private var library
    @Environment(AppModel.self) private var model

    var body: some View {
        let target = library.target(for: model.current)
        Menu {
            if model.current != nil {
                Button("Use selected TV") { library.choose(nil, for: model.current) }
            }
            ForEach(library.sessions) { session in
                Button(session.title) { library.choose(session, for: model.current) }
            }
        } label: {
            let title = target?.title ?? String(localized: "Choose…")
            Label(library.provider == .jellyfin ? String(localized: "Jellyfin plays on: \(title)")
                  : String(localized: "Plex plays on: \(title)"), systemImage: "play.tv")
                .font(.footnote.weight(.semibold))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .foregroundStyle(Theme.secondary)
    }
}

struct WatchLibraryRoute: Hashable {
    let item: WatchItem
    let server: WatchLibraryStore.Server
    let provider: WatchProvider

    init(_ item: WatchItem, on server: WatchLibraryStore.Server, provider: WatchProvider) {
        self.item = item
        self.server = server
        self.provider = provider
    }
}

extension View {
    func watchLibraryDestinations(jellyfin: WatchLibraryStore, plex: WatchLibraryStore) -> some View {
        navigationDestination(for: WatchLibraryRoute.self) { route in
            let library = route.provider == .jellyfin ? jellyfin : plex
            if route.server == library.server, library.isReady {
                Group {
                    if route.item.type == "Series" {
                        SeriesView(series: route.item, server: route.server)
                    } else {
                        LibraryGallery(folder: route.item, server: route.server)
                    }
                }
                .environment(library)
                .id(library.credentialRevision)
            }
        }
    }
}

// MARK: - Library gallery

private struct LibraryGallery: View {
    @Environment(WatchLibraryStore.self) private var library
    private enum LoadState {
        case loading, failed
        case loaded([WatchItem])
    }

    private struct LoadRequest: Equatable {
        let search: String
        let retryCount: Int
    }

    let folder: WatchItem
    let server: WatchLibraryStore.Server
    @State private var loadState: LoadState = .loading
    @State private var query = ""
    @State private var retryCount = 0

    var body: some View {
        let request = LoadRequest(search: query.trimmingCharacters(in: .whitespacesAndNewlines), retryCount: retryCount)
        ScrollView {
            switch loadState {
            case .loaded(let items):
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14)], spacing: 18) {
                    ForEach(items) { Poster(item: $0) }
                }
                .padding(20)
                if items.isEmpty {
                    Text(request.search.isEmpty ? "This library is empty." : "Nothing matches.").foregroundStyle(Theme.secondary)
                }
            case .loading:
                ProgressView().padding(40)
            case .failed:
                VStack(spacing: 12) {
                    Text(library.provider == .jellyfin ? String(localized: "Couldn't load the Jellyfin library.")
                         : String(localized: "Couldn't load the Plex library.")).foregroundStyle(Theme.secondary)
                    Button("Try again") { retryCount += 1 }
                }
                .frame(maxWidth: .infinity)
                .padding(24)
            }
        }
        .background(Theme.background)
        .navigationTitle(folder.name)
        .searchable(text: $query, prompt: "Search \(folder.name)")
        .task(id: request) { await load(request) }
    }

    private func load(_ request: LoadRequest) async {
        guard !Task.isCancelled, library.server == server else { return }
        loadState = .loading
        do {
            let search = request.search.isEmpty ? nil : request.search
            if search != nil { try await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled, library.server == server else { return }
            guard let api = library.api else {
                loadState = .failed
                return
            }
            let items = try await api.items(user: server.userID, parent: folder.id, search: search)
            guard !Task.isCancelled, library.server == server else { return }
            loadState = .loaded(items)
        } catch {
            guard !Task.isCancelled, library.server == server else { return }
            loadState = .failed
        }
    }
}

/// A 2:3 poster. Shows and folders open; movies play.
private struct Poster: View {
    @Environment(WatchLibraryStore.self) private var library
    @Environment(AppModel.self) private var model
    let item: WatchItem
    @State private var asking = false

    var body: some View {
        if item.isPlayable {
            Button {
                if item.resumeTicks != nil { asking = true } else { play(resume: false) }
            } label: { poster }
            .buttonStyle(PressScaleStyle())
            .contextMenu { PinButton(item: item) }
            .confirmationDialog(item.name, isPresented: $asking) {
                Button("Resume") { play(resume: true) }
                Button("Play from the beginning") { play(resume: false) }
            }
        } else if let server = library.server {
            NavigationLink(value: WatchLibraryRoute(item, on: server, provider: library.provider)) { poster }
                .buttonStyle(PressScaleStyle())
                .contextMenu { PinButton(item: item) }
        }
    }

    private var poster: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.white.opacity(0.06)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay {
                    WatchArtwork(item: item, width: 300) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Text(item.name).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
                            .multilineTextAlignment(.center).padding(6)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if item.userData?.played == true {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, library.tint).padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(item.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.label).lineLimit(1)
            if let year = item.year {
                Text(String(year)).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private func play(resume: Bool) {
        Haptics.tap()
        library.play(item, resume: resume, on: model.current, launch: model.launch(_:isCurrent:))
    }
}

private struct NowPlaying: View {
    @Environment(WatchLibraryStore.self) private var library
    let session: WatchPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(session.title).font(.caption).foregroundStyle(.secondary)
            if let item = session.nowPlaying {
                Text(item.seriesName.map { "\($0) — \(item.label)" } ?? item.label).font(.headline).lineLimit(2)
                if let position = session.playState?.positionTicks, let total = item.runTimeTicks, total > 0 {
                    ProgressView(value: Double(position), total: Double(total)).tint(library.tint)
                }
                HStack(spacing: 28) {
                    control("gobackward.30") { library.send(.seek, to: session, seekBy: -30) }
                        .disabled(library.provider == .plex && session.playState?.positionTicks == nil)
                    control(session.playState?.isPaused == true ? "play.fill" : "pause.fill") { library.send(.playPause, to: session) }
                    control("goforward.30") { library.send(.seek, to: session, seekBy: 30) }
                        .disabled(library.provider == .plex && session.playState?.positionTicks == nil)
                    control("stop.fill") { library.send(.stop, to: session) }
                    control("forward.end.fill") { library.send(.next, to: session) }
                }
                .frame(maxWidth: .infinity)
            } else {
                Text("Nothing playing").foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func control(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 20, weight: .semibold)) }
            .buttonStyle(.borderless)
    }
}

private struct SeriesView: View {
    private enum LoadState {
        case loading, failed, loaded([WatchItem])
    }

    private struct EpisodeRequest: Equatable {
        let season: String?
        let retry: Int
    }

    @Environment(WatchLibraryStore.self) private var library
    @Environment(AppModel.self) private var model
    let series: WatchItem
    let server: WatchLibraryStore.Server
    @State private var seasons: LoadState = .loading
    @State private var season: String?
    @State private var episodes: LoadState = .loading
    @State private var episodeSeason: String?
    @State private var seasonRetry = 0
    @State private var episodeRetry = 0

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    bigButton(String(localized: "Next episode"), systemImage: "play.fill", filled: true) {
                        library.playNext(in: series, on: model.current, launch: model.launch(_:isCurrent:))
                    }
                    bigButton(String(localized: "Shuffle"), systemImage: "shuffle", filled: false) {
                        library.shuffle(series, on: model.current, launch: model.launch(_:isCurrent:))
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            episodeList
        }
        .navigationTitle(series.name)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                let pinned = library.isPinned(series)
                Button(pinned ? "Unpin" : "Pin to Watch", systemImage: pinned ? "pin.slash" : "pin") {
                    library.togglePin(series)
                }
            }
        }
        .task(id: seasonRetry) {
            guard !Task.isCancelled, library.server == server, let api = library.api else { return }
            seasons = .loading
            let loaded = try? await api.seasons(user: server.userID, series: series.id)
            guard !Task.isCancelled, library.server == server else { return }
            seasons = loaded.map(LoadState.loaded) ?? .failed
            season = loaded?.first { $0.userData?.played != true }?.id ?? loaded?.first?.id
        }
        .task(id: EpisodeRequest(season: season, retry: episodeRetry)) {
            guard !Task.isCancelled, library.server == server, let season, let api = library.api else { return }
            episodeSeason = season
            episodes = .loading
            let loaded = try? await api.episodes(user: server.userID, series: series.id, season: season)
            guard !Task.isCancelled, library.server == server, self.season == season else { return }
            episodes = loaded.map(LoadState.loaded) ?? .failed
        }
    }

    @ViewBuilder private var episodeList: some View {
        switch seasons {
        case .loading:
            ProgressView()
        case .failed:
            retryRow("Couldn't load seasons.") { seasonRetry += 1 }
        case .loaded(let items):
            if items.count > 1 {
                Picker("Season", selection: $season) {
                    ForEach(items) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if items.isEmpty {
                Text("No episodes are available.").foregroundStyle(Theme.secondary)
            } else if episodeSeason != season {
                ProgressView()
            } else {
                switch episodes {
                case .loading:
                    ProgressView()
                case .failed:
                    retryRow("Couldn't load episodes.") { episodeRetry += 1 }
                case .loaded(let items):
                    if items.isEmpty { Text("No episodes are available.").foregroundStyle(Theme.secondary) }
                    ForEach(items) { ItemRow(item: $0) }
                }
            }
        }
    }

    private func retryRow(_ message: LocalizedStringKey, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message).foregroundStyle(Theme.secondary)
            Button("Try again", action: retry).buttonStyle(.borderless)
        }
    }
}

extension SeriesView {
    fileprivate func bigButton(_ title: String, systemImage: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Label(title, systemImage: systemImage)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(filled ? Color.white : Theme.label)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(filled ? library.tint : Color.white.opacity(0.08)))
        }
        .buttonStyle(PressScaleStyle())
    }
}

// MARK: - Pins and now playing

/// Pin or unpin something on the Watch page.
private struct PinButton: View {
    @Environment(WatchLibraryStore.self) private var library
    let item: WatchItem?

    var body: some View {
        if let item {
            let pinned = library.isPinned(item)
            Button(pinned ? "Unpin \(item.name)" : "Pin \(item.name) to Watch", systemImage: pinned ? "pin.slash" : "pin") {
                library.togglePin(item)
            }
        }
    }
}

/// Big posters for the things pinned to the Watch page. Shows open with Next episode and Shuffle.
struct WatchPinnedGrid: View {
    @Environment(WatchLibraryStore.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(library.provider == .plex ? String(localized: "Pinned in Plex") : String(localized: "Pinned"))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 14)], spacing: 16) {
                ForEach(library.pins) { Poster(item: $0) }
            }
        }
    }
}

struct WatchNowPlayingCard: View {
    @Environment(WatchLibraryStore.self) private var library
    @Environment(AppModel.self) private var model

    var body: some View {
        if let target = library.target(for: model.current), target.nowPlaying != nil {
            NowPlaying(session: target)
                .padding(14)
                .background(KeySurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        }
    }
}

extension WatchItem {
    /// What "pin" means for this item: an episode pins its show.
    var pinTarget: WatchItem? {
        guard type == "Episode" else { return self }
        guard let seriesID else { return nil }
        return WatchItem(id: seriesID, name: seriesName ?? name, type: "Series", collectionType: nil, seriesName: nil,
                            seriesID: nil, seasonNumber: nil, episodeNumber: nil, year: nil, overview: nil,
                            runTimeTicks: nil, imageTags: ["Primary": ""], userData: nil)
    }
}

/// One show, movie or episode. Tapping a playable item plays it on the TV.
private struct ItemRow: View {
    @Environment(WatchLibraryStore.self) private var library
    @Environment(AppModel.self) private var model
    let item: WatchItem
    @State private var asking = false

    var body: some View {
        if item.isPlayable {
            Button {
                if item.resumeTicks != nil { asking = true } else { play(resume: false) }
            } label: { row }
            .buttonStyle(.plain)
            .confirmationDialog(item.name, isPresented: $asking) {
                Button("Resume") { play(resume: true) }
                Button("Play from the beginning") { play(resume: false) }
            }
        } else if let server = library.server {
            NavigationLink(value: WatchLibraryRoute(item, on: server, provider: library.provider)) { row }
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            WatchArtwork(item: item, width: 240) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.06)
            }
            .frame(width: item.type == "Episode" ? 96 : 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                if let series = item.seriesName, item.type == "Episode" {
                    Text(series).font(.caption).foregroundStyle(.secondary)
                }
                Text(item.label).font(.body.weight(.medium)).lineLimit(2)
                if let year = item.year, item.type != "Episode" {
                    Text(String(year)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if item.userData?.played == true {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
            } else if item.isPlayable {
                Image(systemName: "play.fill").foregroundStyle(library.tint)
            }
        }
        .contentShape(Rectangle())
    }

    private func play(resume: Bool) {
        Haptics.tap()
        library.play(item, resume: resume, on: model.current, launch: model.launch(_:isCurrent:))
    }
}

/// Progress and errors for the last play request.
struct WatchPlaybackBanner: View {
    @Environment(WatchLibraryStore.self) private var library

    var body: some View {
        Group {
            switch library.playStatus {
            case .idle: EmptyView()
            case .openingApp:
                banner(library.provider == .jellyfin ? String(localized: "Opening Jellyfin on the TV…")
                       : String(localized: "Opening Plex on the TV…"), progress: true)
            case let .starting(name, shuffled):
                banner(shuffled ? String(localized: "Shuffling \(name)…") : String(localized: "Starting \(name)…"), progress: true)
            case let .sent(name, shuffled):
                banner(shuffled ? String(localized: "Playing \(name) on shuffle") : String(localized: "Playing \(name)"), progress: false)
            case .failed(let message): banner(message, progress: false, isError: true)
            }
        }
        .task(id: library.playStatus) {
            if case .sent = library.playStatus {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                library.clearStatus()
            }
        }
    }

    private func banner(_ text: String, progress: Bool, isError: Bool = false) -> some View {
        let message = Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isError ? Theme.power : Theme.label)
            .fixedSize(horizontal: false, vertical: true)
        return HStack(alignment: isError ? .top : .center, spacing: 10) {
            if progress { ProgressView().controlSize(.small) }
            if isError {
                ViewThatFits(in: .vertical) {
                    message
                    ScrollView {
                        message.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: 104, alignment: .topLeading)

                Button {
                    library.clearStatus()
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.secondary)
                .accessibilityLabel(library.provider == .jellyfin ? String(localized: "Dismiss Jellyfin message")
                                    : String(localized: "Dismiss Plex message"))
            } else {
                message.lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}
