import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showingDevices = false
    #if os(iOS)
    @AppStorage(Haptics.preferenceKey) private var hapticsEnabled = true

    private var appLanguageName: String {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: language).localizedString(forIdentifier: language) ?? language
    }
    #endif

    private var openSourceLicense: String {
        guard let url = Bundle.main.url(forResource: "OpenRemote-LICENSE", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return String(localized: "The MIT License is also available in the source repository’s LICENSE file.")
        }
        return text
    }

    private var privacyPolicy: String {
        guard let url = Bundle.main.url(forResource: "RemoteLab-Privacy", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return String(localized: "The privacy policy is unavailable. See the Just a TV Remote source repository for the current policy.")
        }
        return text
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("TV") {
                    Button {
                        showingDevices = true
                    } label: {
                        LabeledContent(
                            model.current?.name ?? String(localized: "No TV selected"),
                            value: model.current.map { $0.brand.shortName } ?? String(localized: "Choose…")
                        )
                    }
                    .buttonStyle(.plain)
                }

                #if os(iOS)
                if model.current != nil {
                    Picker("Open first on this TV", selection: Binding(get: { model.startupTool }, set: model.setStartupTool)) {
                        Text("Last control style").tag(RemoteControlMode?.none)
                        Text("Keyboard").tag(Optional(RemoteControlMode.keyboard))
                        Text("Number pad").tag(Optional(RemoteControlMode.keypad))
                    }
                    .accessibilityIdentifier("remoteStartupTool")
                }
                if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    Section {
                        Link(destination: settingsURL) {
                            LabeledContent {
                                Text(appLanguageName)
                            } label: {
                                Label("App Language", systemImage: "globe")
                            }
                        }
                        .accessibilityHint("Opens system settings")
                        .accessibilityIdentifier("appLanguageSettings")
                    }
                }

                Section {
                    Toggle("Haptic Feedback", isOn: $hapticsEnabled)
                } footer: {
                    Text("Controls feedback added by Just a TV Remote.")
                }

                Section {
                    Toggle("Show remote automatically", isOn: Binding {
                        model.remoteActivity.options.automatic
                    } set: {
                        model.remoteActivity.setAutomatic($0, device: model.current)
                    })
                } header: {
                    Text("Dynamic Island and Lock Screen")
                } footer: {
                    Text("Show a shortcut for your selected TV. After dismissing it, select a TV or turn this setting off and on to show it again.")
                }
                #endif

                Section("Help") {
                    NavigationLink {
                        RemoteGuide(showsCursor: model.supportsCursor)
                    } label: {
                        Label("How to use the remote", systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("remoteGuideInSettings")
                }

                JellyfinSettingsSection()
                PlexSettingsSection()

                ForEach(pinnedLibraries, id: \.provider) { library in
                    pinnedSection(library)
                }

                if model.current != nil {
                    Section {
                        ForEach(model.allApps, id: \.app.id) { entry in
                            Toggle(entry.app.name, isOn: Binding {
                                model.isShown(entry.app)
                            } set: {
                                model.setShown(entry.app, $0)
                            })
                        }
                    } header: {
                        #if os(iOS)
                        Text("Favorite TV Apps")
                        #else
                        Text("Apps on the Watch page")
                        #endif
                    } footer: {
                        #if os(iOS)
                        Text("Other apps you open appear in Recent apps. Touch and hold an app there to remove it.")
                        #endif
                        Text(model.installedApps == nil
                             ? "Your TV doesn't share its app list, so these are popular apps."
                             : "These are the apps installed on your TV.")
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Free and open source", systemImage: "heart.fill")
                            .font(.headline)
                            .foregroundStyle(Theme.accent)
                        Text("Just a TV Remote is an independent fork of Open TV Remote by Nathan Butler, released under the MIT License. No ads, analytics or tracking. TV commands stay on your local network; saved TV details and interface preferences can sync through your iCloud account. TV pairing credentials are excluded from settings sync. Optional Jellyfin sign-in tokens can sync through iCloud Keychain.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Link("Just a TV Remote source", destination: URL(string: "https://github.com/Jenny-Media/open-tv-remote/tree/release")!)
                            .font(.footnote.weight(.semibold))
                        Link("Original project by Nathan Butler", destination: URL(string: "https://github.com/iamnbutler/open-tv-remote")!)
                            .font(.footnote)
                        NavigationLink("Privacy policy") {
                            ScrollView {
                                Text(privacyPolicy)
                                    .font(.body)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding()
                            }
                            .navigationTitle("Privacy")
                            .duoVolumeToolbar()
                        }
                        .font(.footnote)
                        NavigationLink("Open-source license") {
                            ScrollView {
                                Text(openSourceLicense)
                                    .font(.footnote.monospaced())
                                    .textSelection(.enabled)
                                    .padding()
                            }
                            .navigationTitle("MIT License")
                            .duoVolumeToolbar()
                        }
                        .font(.footnote)
                    }
                    .padding(.vertical, 4)
                }

                Section("App icons") {
                    HStack {
                        Link("Adapted from selfh.st", destination: URL(string: "https://selfh.st/icons/")!)
                        Spacer()
                        Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                    }
                    HStack {
                        Link("Dashboard Icons", destination: URL(string: "https://dashboardicons.com/")!)
                        Spacer()
                        Link("Apache 2.0", destination: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!)
                    }
                    HStack {
                        Link("Simple Icons", destination: URL(string: "https://simpleicons.org/")!)
                        Spacer()
                        Link("CC0", destination: URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!)
                    }
                }
                .font(.footnote)
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .duoVolumeToolbar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if !pinnedLibraries.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                }
            }
            #endif
            .sheet(isPresented: $showingDevices) { DevicesSheet() }
        }
        #if os(macOS)
        .frame(width: 460, height: 620)
        #endif
    }

    private var pinnedLibraries: [WatchLibraryStore] {
        [model.jellyfin, model.plex].filter { $0.isReady && !$0.pins.isEmpty }
    }

    private func pinnedSection(_ library: WatchLibraryStore) -> some View {
        Section {
            ForEach(library.pins) { pin in
                Label(pin.name, systemImage: pin.type == "Series" ? "tv" : pin.type == "Movie" ? "film" : "folder")
            }
            .onMove { library.movePins(from: $0, to: $1) }
            .onDelete { library.removePins(at: $0) }
        } header: {
            Text(library.provider == .jellyfin ? String(localized: "Pinned") : String(localized: "Pinned in Plex"))
        } footer: {
            #if os(macOS)
            Text("On Watch, Control-click a show, movie or library, then choose to pin it to Watch.")
            #else
            Text("On Watch, press and hold a show, movie or library, then choose to pin it to Watch.")
            #endif
        }
    }
}

/// Opens settings: the Settings window on the Mac, a sheet elsewhere.
struct SettingsButton: View {
    @Environment(AppModel.self) private var model
    var diameter: CGFloat = 44

    var body: some View {
        #if os(macOS)
        SettingsLink { icon }
            .buttonStyle(.plain)
        #else
        Button { model.showingSettings = true } label: { icon }
            .buttonStyle(.plain)
        #endif
    }

    private var icon: some View {
        Image(systemName: "gearshape.fill")
            .font(.system(size: max(17, 17 * diameter / 48), weight: .semibold))
            .foregroundStyle(Theme.label)
            .frame(width: diameter, height: diameter)
            .background(KeySurface(shape: Circle()))
            .accessibilityLabel("Settings")
    }
}
