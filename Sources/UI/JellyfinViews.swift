import SwiftUI

private extension WatchLibraryStore {
    var tint: Color {
        provider == .jellyfin ? Color(red: 0.42, green: 0.27, blue: 0.82) : Color(red: 0.9, green: 0.63, blue: 0.05)
    }
}

// MARK: - Settings (in the TV list)

struct JellyfinSettingsSection: View {
    var setupFocus: FocusState<LibrarySetupField?>.Binding? = nil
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
        } else if jellyfin.usesDemoLibrary {
            EmptyView()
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
                    .librarySetupField(.jellyfinAddress, focus: setupFocus)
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
                .librarySetupField(.username, focus: setupFocus)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            SecureField("Password", text: $password)
                .librarySetupField(.password, focus: setupFocus)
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
    @Environment(\.watchJellyfinPlaybackGuidance) private var playbackGuidance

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
                        let card = Card(item: item, title: item.seriesName ?? item.name,
                                        subtitle: item.type == "Episode" ? item.label : nil, progress: item.progress)
                        Group {
                            if playbackGuidance != nil {
                                card
                            } else {
                                Button {
                                    Haptics.tap()
                                    library.play(item, resume: true, on: model.current, launch: model.launch)
                                } label: { card }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                        .contextMenu {
                            if playbackGuidance == nil {
                                Button("Play from the beginning", systemImage: "backward.end") {
                                    library.play(item, resume: false, on: model.current, launch: model.launch)
                                }
                            }
                            PinButton(item: item.pinTarget)
                        }
                    }
                }
            }
            if let server = library.server, !library.libraries.isEmpty {
                row(String(localized: "Libraries")) {
                    ForEach(library.libraries) { folder in
                        WatchLibraryLink(route: WatchLibraryRoute(folder, on: server, provider: library.provider)) {
                            Card(item: folder, title: folder.name, subtitle: nil, progress: nil)
                        }
                        .buttonStyle(PressScaleStyle())
                        .contextMenu { PinButton(item: folder) }
                    }
                }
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
            let request = Request(server: library.server, revision: library.credentialRevision, itemID: item.id,
                                  tags: item.imageTags, width: width, wide: wide)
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
        let itemID: String
        let tags: [String: String]?
        let width: Int
        let wide: Bool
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

/// Keep the push on the browser's path when the window also hosts a system toolbar.
private struct WatchLibraryLink<Label: View>: View {
    @Environment(\.watchPath) private var path
    let route: WatchLibraryRoute
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button { path.wrappedValue.append(route) } label: { label() }
    }
}

struct WatchLibraryPage<Trailing: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.watchBrowserIsActive) private var browserIsActive
    let route: WatchLibraryRoute
    let isCurrent: Bool
    let goBack: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        let library = route.provider == .jellyfin ? model.jellyfin : model.plex
        let isSeries = route.item.type == "Series"
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                header(library: library, inlineTitle: true)
                VStack(alignment: .leading, spacing: 2) {
                    header(library: library, inlineTitle: false)
                    pageTitle.padding(.horizontal, 8).padding(.bottom, 4)
                }
            }
            .padding(.horizontal, 8)

            if route.server == library.server, library.isReady {
                Group {
                    if isSeries {
                        SeriesView(route: route)
                    } else {
                        LibraryGallery(route: route)
                    }
                }
                .environment(library)
                .environment(\.watchJellyfinPlaybackGuidance, library.jellyfinPlaybackGuidance(for: model.current))
                .id(library.credentialRevision)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
    }

    private var pageTitle: some View {
        Text(route.item.name)
            .font(.headline)
            .lineLimit(2)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("watchPageTitle")
    }

    private func header(library: WatchLibraryStore, inlineTitle: Bool) -> some View {
        let isSeries = route.item.type == "Series"
        return HStack(spacing: 8) {
            if isCurrent {
                Button(action: goBack) {
                    Image(systemName: "chevron.backward")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .accessibilityIdentifier("watchLibraryBack")
                .keyboardShortcut(browserIsActive ? KeyboardShortcut("[", modifiers: .command) : nil)
            } else {
                Color.clear.frame(width: 44, height: 44)
            }

            if inlineTitle { pageTitle.fixedSize(horizontal: true, vertical: false) }
            Spacer(minLength: 0)

            if isSeries && route.server == library.server && library.isReady {
                let pinned = library.isPinned(route.item)
                Button {
                    library.togglePin(route.item)
                } label: {
                    Image(systemName: pinned ? "pin.slash" : "pin")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pinned ? "Unpin" : "Pin to Watch")
            }
            if isCurrent { trailing() }
        }
    }
}

// MARK: - Library gallery

private struct LibraryGallery: View {
    @Environment(WatchLibraryStore.self) private var library
    @Environment(AppModel.self) private var model
    @Environment(\.watchPath) private var path
    @Environment(\.watchBrowserIsActive) private var browserIsActive
    @Environment(\.watchJellyfinPlaybackGuidance) private var playbackGuidance
    @Environment(\.compactWatchSearch) private var compactSearch
    @FocusState private var searching: Bool
    private enum LoadState {
        case loading, failed
        case loaded([WatchItem])
    }

    private struct LoadRequest: Equatable {
        let search: String
        let retryCount: Int
    }

    let route: WatchLibraryRoute
    private var folder: WatchItem { route.item }
    private var server: WatchLibraryStore.Server { route.server }
    @Environment(\.watchBrowser) private var browser
    @State private var loadState: LoadState = .loading
    @State private var retryCount = 0

    var body: some View {
        let query = Binding(get: { browser.wrappedValue.queries[route] ?? "" },
                            set: { browser.wrappedValue.queries[route] = $0 })
        let request = LoadRequest(search: query.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines), retryCount: retryCount)
        ScrollView {
            if browserIsActive, path.wrappedValue.last == route,
               playbackGuidance != nil || library.showsJellyfinOpenAction(for: model.current) {
                WatchJellyfinPlaybackActions(guidance: playbackGuidance)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }
            switch loadState {
            case .loaded(let items):
                let column = GridItem(compactSearch ? .flexible() : .adaptive(minimum: 104), spacing: 14)
                LazyVGrid(columns: [column], spacing: compactSearch ? 8 : 18) {
                    ForEach(items) { Poster(item: $0, compact: compactSearch) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, compactSearch ? 4 : 20)
                .accessibilityIdentifier("watchLibraryGrid")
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
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.secondary)
                    .accessibilityHidden(true)
                TextField("Search \(folder.name)", text: query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onSubmit { searching = false }
                    .accessibilityIdentifier("watchLibrarySearch")
                if !query.wrappedValue.isEmpty {
                    Button {
                        query.wrappedValue = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                    .accessibilityIdentifier("watchClearSearch")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.keyTop, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
            .background(Theme.background)
        }
        .background(Theme.background)
        .onChange(of: path.wrappedValue) { searching = false }
        .onChange(of: browserIsActive) { _, active in if !active { searching = false } }
        .onAppear {
            if browserIsActive && path.wrappedValue.last == route && browser.wrappedValue.focusedSearch == route {
                searching = true
            }
        }
        .onChange(of: searching) { _, focused in
            if focused { browser.wrappedValue.focusedSearch = route }
            else if browser.wrappedValue.focusedSearch == route { browser.wrappedValue.focusedSearch = nil }
        }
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
    @Environment(\.watchJellyfinPlaybackGuidance) private var playbackGuidance
    let item: WatchItem
    var compact = false
    @State private var asking = false

    var body: some View {
        if item.isPlayable && playbackGuidance != nil {
            poster.contextMenu { PinButton(item: item) }
        } else if item.isPlayable {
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
            WatchLibraryLink(route: WatchLibraryRoute(item, on: server, provider: library.provider)) { poster }
                .buttonStyle(PressScaleStyle())
                .contextMenu { PinButton(item: item) }
        }
    }

    @ViewBuilder private var poster: some View {
        if compact {
            WatchItemRowLabel(item: item)
        } else {
            artwork
        }
    }

    private var artwork: some View {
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
        library.play(item, resume: resume, on: model.current, launch: model.launch)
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
    @Environment(\.watchJellyfinPlaybackGuidance) private var playbackGuidance
    @Environment(\.watchBrowser) private var browser
    let route: WatchLibraryRoute
    private var series: WatchItem { route.item }
    private var server: WatchLibraryStore.Server { route.server }
    @State private var seasons: LoadState = .loading
    @State private var season: String?
    @State private var episodes: LoadState = .loading
    @State private var episodeSeason: String?
    @State private var seasonRetry = 0
    @State private var episodeRetry = 0

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    if playbackGuidance == nil {
                        HStack(spacing: 10) {
                            bigButton(String(localized: "Next episode"), systemImage: "play.fill", filled: true) {
                                library.playNext(in: series, on: model.current, launch: model.launch)
                            }
                            bigButton(String(localized: "Shuffle"), systemImage: "shuffle", filled: false) {
                                library.shuffle(series, on: model.current, launch: model.launch)
                            }
                        }
                    }
                    WatchJellyfinPlaybackActions(guidance: playbackGuidance)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            episodeList
        }
        .accessibilityIdentifier("watchEpisodeList")
        .scrollContentBackground(.hidden)
        .padding(.horizontal, 20)
        .background(Theme.background)
        .task(id: seasonRetry) {
            guard !Task.isCancelled, library.server == server, let api = library.api else { return }
            seasons = .loading
            let loaded = try? await api.seasons(user: server.userID, series: series.id)
            guard !Task.isCancelled, library.server == server else { return }
            seasons = loaded.map(LoadState.loaded) ?? .failed
            if let selected = browser.wrappedValue.selectedSeasons[route],
               loaded?.contains(where: { $0.id == selected }) == true {
                season = selected
            } else {
                season = loaded?.first { $0.userData?.played != true }?.id ?? loaded?.first?.id
            }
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
                Picker("Season", selection: Binding(get: { season }, set: { selection in
                    season = selection
                    browser.wrappedValue.selectedSeasons[route] = selection
                })) {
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
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 6)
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

extension WatchItem {
    fileprivate var playbackTitle: String { seriesName.map { "\($0) — \(label)" } ?? label }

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
    @Environment(\.watchJellyfinPlaybackGuidance) private var playbackGuidance
    let item: WatchItem
    @State private var asking = false

    var body: some View {
        if item.isPlayable && playbackGuidance != nil {
            row
        } else if item.isPlayable {
            Button {
                if item.resumeTicks != nil { asking = true } else { play(resume: false) }
            } label: { row }
            .buttonStyle(.plain)
            .confirmationDialog(item.name, isPresented: $asking) {
                Button("Resume") { play(resume: true) }
                Button("Play from the beginning") { play(resume: false) }
            }
        } else if let server = library.server {
            WatchLibraryLink(route: WatchLibraryRoute(item, on: server, provider: library.provider)) { row }
        }
    }

    private var row: some View { WatchItemRowLabel(item: item) }

    private func play(resume: Bool) {
        Haptics.tap()
        library.play(item, resume: resume, on: model.current, launch: model.launch)
    }
}

private struct WatchItemRowLabel: View {
    @Environment(WatchLibraryStore.self) private var library
    @Environment(\.watchJellyfinPlaybackGuidance) private var playbackGuidance
    let item: WatchItem

    var body: some View {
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
            } else if item.isPlayable && playbackGuidance == nil {
                Image(systemName: "play.fill").foregroundStyle(library.tint)
            }
        }
        .contentShape(Rectangle())
    }
}

extension WatchLibraryStore.PlayStatus {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    var showsFeedback: Bool {
        switch self {
        case .openingApp, .starting, .sent, .requestSent, .failed: true
        case .idle: false
        }
    }

}

/// The selected player stays separate from the library being browsed.
struct WatchPlaybackDock: View {
    enum Placement { case sidebar, book, compact }

    @Environment(AppModel.self) private var model
    @Environment(\.watchPlaybackSheet) private var playbackSheet
    let placement: Placement

    var body: some View {
        if model.showsWatchPlaybackDock, let library = model.watchPlaybackLibrary {
            switch placement {
            case .sidebar:
                WatchPlayerPanel(library: library, showsArtwork: true) { playbackSheet.wrappedValue = .players }
            case .book:
                WatchPlayerPanel(library: library) { playbackSheet.wrappedValue = .players }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            case .compact:
                miniPlayer(library)
            }
        }
    }

    private func miniPlayer(_ library: WatchLibraryStore) -> some View {
        let session = library.playbackPresentation(for: model.current)
        return HStack(spacing: 12) {
            Button {
                playbackSheet.wrappedValue = .controls
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    if let session {
                        WatchPlayingTitle(item: session.item)
                            .lineLimit(1)
                    } else {
                        WatchPlaybackPlaceholder(library: library)
                    }
                    WatchPlayerTarget(label: library.playbackTargetLabel(for: model.current))
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("watchOpenPlaybackControls")
            if let session {
                WatchTransportButton(session: session, library: library)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(KeySurface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(Theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("watchMiniPlayer")
    }
}

struct WatchPlaybackStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let library = model.watchLibraries.first(where: { $0.playStatus.showsFeedback }) {
            VStack(alignment: .leading, spacing: 4) {
                WatchPlayerTarget(label: library.playerLabel(name: library.playbackFeedbackTarget))
                    .accessibilityIdentifier("watchPlaybackFeedbackTarget")
                WatchPlaybackFeedback(library: library)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .background(Theme.background)
        }
    }
}

private struct WatchPlaybackPlaceholder: View {
    @Environment(AppModel.self) private var model
    let library: WatchLibraryStore

    var body: some View {
        Text(library.isUpdatingPlayback(for: model.current) ? "Updating playback…" : "Nothing playing")
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
    }
}

private struct WatchPlayingTitle: View {
    let item: WatchItem?

    var body: some View {
        if let item {
            Text(item.playbackTitle)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("watchPlayingTitle")
        } else {
            Text("Playback")
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("watchGenericPlaybackTitle")
        }
    }
}

struct WatchJellyfinPlaybackActions: View {
    @Environment(AppModel.self) private var model
    @Environment(WatchLibraryStore.self) private var library
    let guidance: WatchLibraryStore.JellyfinPlaybackGuidance?
    @State private var openFailed = false

    private func message(hasAlternatives: Bool) -> LocalizedStringKey? {
        switch guidance {
        case nil: nil
        case .manualRoku: "Choose the video in Jellyfin on your Roku."
        case .choosePlayer:
            if !hasAlternatives {
                "No Jellyfin player is available. Open Jellyfin on the device you want to use and make sure you're signed in."
            } else if library.destination(for: model.current).selectedClient != nil {
                "The selected Jellyfin player is unavailable."
            } else {
                nil
            }
        }
    }

    private var openTitle: LocalizedStringKey {
        model.current?.brand == .roku ? "Open Jellyfin on Roku" : "Open Jellyfin on TV"
    }

    var body: some View {
        let canOpen = library.showsJellyfinOpenAction(for: model.current)
        if guidance != nil || canOpen {
            actions(canOpen: canOpen)
                .padding(guidance == nil ? 0 : 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if guidance != nil { KeySurface(shape: RoundedRectangle(cornerRadius: 14)) }
                }
                .onChange(of: model.currentID) { openFailed = false }
        }
    }

    private func actions(canOpen: Bool) -> some View {
        let players = guidance != nil || library.playStatus.isFailure ? library.jellyfinAlternatePlayers(for: model.current) : []
        return VStack(alignment: .leading, spacing: 6) {
            if let message = message(hasAlternatives: !players.isEmpty) {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(guidance == .manualRoku ? "watchRokuPlaybackNotice" : "watchJellyfinPlaybackNotice")
            }

            if canOpen {
                Button {
                    openFailed = !model.openJellyfinOnTV()
                } label: {
                    Label(openTitle, systemImage: "arrow.up.right.square")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .accessibilityIdentifier(model.current?.brand == .roku ? "watchOpenJellyfinOnRoku" : "watchOpenJellyfinOnTV")
            }

            if let tv = model.current {
                if canOpen && tv.brand == .roku && model.jellyfinRokuLaunchUnconfirmed {
                    Text("Couldn't confirm Jellyfin opened on \(tv.name). Check the TV or open Jellyfin there.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                } else if canOpen && openFailed {
                    Text("Couldn't open Jellyfin on \(tv.name). Connect to the TV or open Jellyfin directly.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
            }

            if !players.isEmpty {
                Menu {
                    ForEach(players) { player in
                        Button(player.displayName ?? player.title) {
                            model.selectWatchPlayback(library, player: player)
                        }
                        .accessibilityIdentifier("watchChoosePlayback-\(player.id)")
                    }
                } label: {
                    Text("Choose another player")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("watchChooseAlternatePlayer")
            }
        }
    }
}

struct WatchPlaybackControlsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showingPlayers = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }
                }
                if let selected = model.watchPlaybackLibrary {
                    WatchPlayerPanel(library: selected) { showingPlayers = true }
                }
            }
            .padding(20)
        }
        .background(Theme.background)
        #if os(macOS)
        .frame(minWidth: 340, minHeight: 240)
        #endif
        .sheet(isPresented: $showingPlayers, onDismiss: dismissIfIdle) {
            WatchPlayerSheet()
        }
        .onChange(of: model.showsWatchPlaybackDock, initial: true) { _, _ in
            if !showingPlayers { dismissIfIdle() }
        }
    }

    private func dismissIfIdle() {
        if !model.showsWatchPlaybackDock { dismiss() }
    }
}

private struct WatchPlayerPicker: View {
    @Environment(AppModel.self) private var model
    let library: WatchLibraryStore
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                WatchPlayerTarget(label: library.playbackTargetLabel(for: model.current))
                Image(systemName: "chevron.down").font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watchPlaybackPlayerPicker")
    }
}

struct WatchPlayerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var destinationProvider: WatchProvider?

    var body: some View {
        NavigationStack {
            List {
                if let destinationProvider,
                   let library = model.watchLibraries.first(where: { $0.provider == destinationProvider }) {
                    WatchPlayerTarget(label: library.playbackTargetLabel(for: model.current))
                        .accessibilityIdentifier("watchCurrentDestination")
                }
                ForEach(model.watchLibraries, id: \.provider) { candidate in
                    Section(candidate.provider.name) {
                        if model.watchLibraries.count > 1 {
                            Button("Control \(candidate.provider.name)") {
                                dismiss()
                                model.selectWatchControls(candidate)
                            }
                            .accessibilityIdentifier("watchControlProvider-\(candidate.provider.rawValue)")
                        }
                        if model.current != nil {
                            Button("Use selected TV") { select(candidate, player: nil) }
                        }
                        ForEach(candidate.availablePlayers(for: model.current)) { player in
                            let name = player.displayName ?? player.title
                            Button(name) { select(candidate, player: player) }
                                .accessibilityLabel(candidate.provider.name + " · " + name)
                                .accessibilityIdentifier("watchChoosePlayback-\(player.id)")
                        }
                    }
                }
            }
            .navigationTitle(destinationProvider != nil ? "Playback destination" : "Now Playing")
            .duoVolumeToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 280)
        #endif
    }

    private func select(_ candidate: WatchLibraryStore, player: WatchPlayer?) {
        dismiss()
        model.selectWatchPlayback(candidate, player: player)
    }
}

extension WatchLibraryStore {
    func playbackTargetLabel(for tv: TVDevice?) -> String {
        playerLabel(name: playbackTargetName(for: tv))
    }

    fileprivate func playerLabel(name: String?) -> String {
        name.map { "\(provider.name) · \($0)" } ?? provider.name
    }
}

private struct WatchPlayerTarget: View {
    let label: String

    var body: some View {
        Label {
            Text(label)
                .lineLimit(2)
        } icon: {
            Image(systemName: "tv")
        }
        .font(.caption)
        .foregroundStyle(Theme.secondary)
    }
}

private struct WatchPlayerPanel: View {
    @Environment(AppModel.self) private var model
    let library: WatchLibraryStore
    var showsArtwork = false
    let openPicker: () -> Void

    var body: some View {
        let session = library.playbackPresentation(for: model.current)
        VStack(alignment: .leading, spacing: showsArtwork ? 12 : 6) {
            Text("Now Playing").font(.headline)
            WatchPlayerPicker(library: library, open: openPicker)
            if let session {
                if let item = session.item, showsArtwork {
                    Rectangle().fill(Theme.well)
                        .aspectRatio(16.0 / 9, contentMode: .fit)
                        .overlay {
                            WatchArtwork(item: item, width: 512, wide: true) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Image(systemName: "film").foregroundStyle(Theme.secondary)
                            }
                            .environment(library)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                }
                WatchPlayingTitle(item: session.item)
                if let position = session.positionTicks, let total = session.item?.runTimeTicks, total > 0 {
                    ProgressView(value: Double(min(max(0, position), total)), total: Double(total))
                        .tint(library.tint)
                        .accessibilityLabel("Playback")
                }
                transport(session)
            } else {
                WatchPlaybackPlaceholder(library: library)
            }
        }
        .padding(showsArtwork ? 16 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KeySurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("watchNowPlayingPanel")
    }

    private func transport(_ session: WatchLibraryStore.PlaybackPresentation) -> some View {
        let canSeek = session.plex == nil || session.positionTicks != nil
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                WatchTransportButton(session: session, library: library, action: .back).disabled(!canSeek)
                WatchTransportButton(session: session, library: library)
                WatchTransportButton(session: session, library: library, action: .forward).disabled(!canSeek)
                WatchTransportButton(session: session, library: library, action: .stop)
                WatchTransportButton(session: session, library: library, action: .next)
            }
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    WatchTransportButton(session: session, library: library, action: .back).disabled(!canSeek)
                    WatchTransportButton(session: session, library: library)
                    WatchTransportButton(session: session, library: library, action: .forward).disabled(!canSeek)
                }
                HStack(spacing: 4) {
                    WatchTransportButton(session: session, library: library, action: .stop)
                    WatchTransportButton(session: session, library: library, action: .next)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct WatchTransportButton: View {
    enum Action { case playPause, back, forward, stop, next }

    @Environment(AppModel.self) private var model
    let session: WatchLibraryStore.PlaybackPresentation
    let library: WatchLibraryStore
    var action: Action = .playPause

    var body: some View {
        let paused = session.isPaused
        let tvID = model.currentID
        let presentation: (symbol: String, label: LocalizedStringKey) = switch action {
        case .playPause: paused ? ("play.fill", "Play") : ("pause.fill", "Pause")
        case .back: ("gobackward.30", "Back 30 seconds")
        case .forward: ("goforward.30", "Forward 30 seconds")
        case .stop: ("stop.fill", "Stop")
        case .next: ("forward.end.fill", "Next episode")
        }
        let enabled = library.playbackControlsEnabled
        Button {
            guard enabled else { return }
            let (command, offset): (WatchPlaybackControl, Int64?) = switch action {
            case .playPause: (.playPause, nil)
            case .back: (.seek, -30)
            case .forward: (.seek, 30)
            case .stop: (.stop, nil)
            case .next: (.next, nil)
            }
            library.send(command, to: session, on: model.current, seekBy: offset) {
                model.currentID == tvID && model.watchPlaybackLibrary === library
                    && library.target(for: model.current)?.id == session.player.id
            }
        } label: {
            Image(systemName: presentation.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(action == .playPause ? Color.black : Theme.label)
                .frame(width: 44, height: 44)
                .background(action == .playPause ? Theme.accent : Theme.keyTop, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(presentation.label)
    }
}

/// Playback feedback belongs to the affected player.
private struct WatchPlaybackFeedback: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let library: WatchLibraryStore

    var body: some View {
        switch library.playStatus {
        case .idle: EmptyView()
        case .openingApp:
            message(library.provider == .jellyfin ? String(localized: "Opening Jellyfin on the TV…")
                    : String(localized: "Opening Plex on the TV…"))
        case let .starting(name, shuffled):
            message(shuffled ? String(localized: "Shuffling \(name)…") : String(localized: "Starting \(name)…"))
        case let .sent(name, shuffled):
            message(shuffled ? String(localized: "Playing \(name) on shuffle") : String(localized: "Playing \(name)"),
                    confirmed: true)
        case .requestSent: message(String(localized: "Play request sent"), confirmed: true)
        case .failed(let text): message(text, isError: true)
        }
    }

    private func message(_ text: String, isError: Bool = false, confirmed: Bool = false) -> some View {
        let message = Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isError ? Theme.power : Theme.label)
            .fixedSize(horizontal: false, vertical: true)
        return HStack(alignment: .center, spacing: 10) {
            if confirmed {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
            } else if !isError {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            if isError {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        ViewThatFits(in: .vertical) {
                            message
                            ScrollView { message }
                        }
                        .frame(maxHeight: 104, alignment: .topLeading)
                    } else {
                        message
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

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
                if library.provider == .jellyfin && library.playStatus == .openingApp {
                    Button("Cancel") { library.cancelPlayback() }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .frame(minHeight: 44)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background((isError ? Theme.power : Theme.accent).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("watchPlaybackFeedback")
    }
}
