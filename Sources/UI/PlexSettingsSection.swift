import SwiftUI

struct PlexSettingsSection: View {
    var setupFocus: FocusState<LibrarySetupField?>.Binding? = nil
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var token = ""
    @State private var editingConnection: WatchLibraryStore.Server?

    var body: some View {
        @Bindable var plex = model.plex
        Section {
            Toggle("Plex", isOn: $plex.isEnabled)
                .accessibilityIdentifier("plexEnabled")
            if plex.isEnabled {
                if plex.needsPlexConnectionConfirmation {
                    connectionConfirmation
                } else if let server = plex.server, plex.isReady, editingConnection == nil {
                    Label(server.name, systemImage: "checkmark.circle.fill")
                    if !plex.usesDemoLibrary {
                        Button("Update Plex connection") {
                            address = server.url.absoluteString
                            token = ""
                            editingConnection = server
                        }
                    }
                    Button("Disconnect", role: .destructive) { plex.signOut() }
                } else if !plex.usesDemoLibrary {
                    connectionForm
                }
                if let error = plex.signInError {
                    Text(error).font(.footnote).foregroundStyle(Theme.power)
                }
            }
        } footer: {
            Text("Browse your Plex library and play shows and movies on your TV’s Plex app.")
        }
        .onAppear {
            if address.isEmpty, let server = plex.server { address = server.url.absoluteString }
        }
        .onDisappear { token = "" }
        .onChange(of: plex.isReady) { _, ready in
            if ready { token = "" }
        }
        .onChange(of: plex.isEnabled) { _, enabled in
            if !enabled { stopEditing() }
        }
        .onChange(of: plex.isSigningIn) { _, signingIn in
            if !signingIn, !plex.needsPlexConnectionConfirmation, plex.signInError == nil { stopEditing() }
        }
    }

    private func stopEditing() {
        editingConnection = nil
        token = ""
    }

    @ViewBuilder private var connectionConfirmation: some View {
        let plex = model.plex
        Text("Plex couldn’t confirm this is the same account. Your pins and player choices will stay with the previous connection.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        Button("Save") {
            plex.confirmPlexConnectionUpdate()
            if plex.signInError == nil { stopEditing() }
        }
        Button("Cancel") {
            plex.cancelSignIn()
            stopEditing()
        }
    }

    @ViewBuilder private var connectionForm: some View {
        let plex = model.plex
        ForEach(plex.found) { server in
            Button {
                address = server.url.absoluteString
            } label: {
                Label(server.name, systemImage: "server.rack")
            }
        }
        if plex.isScanning {
            ProgressView("Looking for Plex servers…")
        } else {
            Button("Find Plex servers") { plex.scan() }
        }
        TextField("Local server IP address", text: $address, prompt: Text(verbatim: "192.168.1.10:32400"))
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            #endif
            .autocorrectionDisabled()
            .accessibilityIdentifier("plexServerAddress")
            .librarySetupField(.plexAddress, focus: setupFocus)
        SecureField("Plex token", text: $token)
            .autocorrectionDisabled()
            .accessibilityIdentifier("plexToken")
            .librarySetupField(.token, focus: setupFocus)
        if editingConnection != nil {
            Text("Pins and player choices carry over when Plex verifies the same account.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        Link("Find your Plex token", destination: URL(string: "https://support.plex.tv/articles/204059436-finding-an-authentication-token-x-plex-token/")!)
            .font(.footnote)
        if plex.isSigningIn {
            ProgressView("Connecting…")
            Button("Cancel") {
                plex.cancelSignIn()
                stopEditing()
            }
        } else {
            let title: LocalizedStringKey = editingConnection == nil ? "Connect" : "Save"
            Button(title) {
                guard let url = PlexAPI.localURL(address) else { return }
                plex.connectPlex(to: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines), updating: editingConnection)
            }
            .disabled(PlexAPI.localURL(address) == nil || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if editingConnection != nil {
                Button("Cancel") {
                    plex.cancelSignIn()
                    stopEditing()
                }
            }
        }
    }
}
