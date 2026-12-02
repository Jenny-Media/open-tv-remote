import SwiftUI

struct PlexSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var token = ""

    var body: some View {
        @Bindable var plex = model.plex
        Section {
            Toggle("Plex", isOn: $plex.isEnabled)
                .accessibilityIdentifier("plexEnabled")
            if plex.isEnabled {
                if let server = plex.server, plex.isReady {
                    Label(server.name, systemImage: "checkmark.circle.fill")
                    Button("Disconnect", role: .destructive) { plex.signOut() }
                } else {
                    connectionForm
                }
            }
        } footer: {
            Text("Browse your Plex library and play shows and movies on your TV’s Plex app.")
        }
        .onDisappear { token = "" }
        .onChange(of: plex.isReady) { _, ready in
            if ready { token = "" }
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
        TextField("Local server address", text: $address, prompt: Text(verbatim: "192.168.1.10:32400"))
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            #endif
            .autocorrectionDisabled()
            .accessibilityIdentifier("plexServerAddress")
        SecureField("Plex token", text: $token)
            .autocorrectionDisabled()
            .accessibilityIdentifier("plexToken")
        Link("Find your Plex token", destination: URL(string: "https://support.plex.tv/articles/204059436-finding-an-authentication-token-x-plex-token/")!)
            .font(.footnote)
        if plex.isSigningIn {
            ProgressView("Connecting…")
            Button("Cancel") { plex.cancelSignIn() }
        } else {
            Button("Connect") {
                guard let url = PlexAPI.localURL(address) else { return }
                plex.connectPlex(to: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            .disabled(PlexAPI.localURL(address) == nil || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if let error = plex.signInError {
            Text(error).font(.footnote).foregroundStyle(Theme.power)
        }
    }
}
