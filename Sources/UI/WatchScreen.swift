import SwiftUI

/// The second page: things to watch from media servers and TV apps.
struct WatchScreen: View {
    @Environment(AppModel.self) private var model
    var openApps: (() -> Void)?

    var body: some View {
        let libraries = [model.jellyfin, model.plex].filter(\.isReady)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                ForEach(libraries, id: \.provider) { library in
                    Group {
                        WatchNowPlayingCard()
                        if !library.pins.isEmpty { WatchPinnedGrid() }
                    }
                    .environment(library)
                }
                apps
                ForEach(libraries, id: \.provider) { library in
                    VStack(alignment: .leading, spacing: 10) {
                        if libraries.count > 1 { Text(library.provider.name).font(.headline) }
                        WatchLibraryRows()
                    }
                    .environment(library)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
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
