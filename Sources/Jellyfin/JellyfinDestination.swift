/// A picker choice belongs to a Jellyfin client. Automatic selection belongs to the selected TV.
struct JellyfinDestination {
    let tvHost: String?
    var selectedClient: String?

    func session(in sessions: [JellyfinSession]) -> JellyfinSession? {
        if let selectedClient { return sessions.first { $0.destinationID == selectedClient } }
        guard let tvHost else { return nil }
        let local = sessions.filter { $0.isAt(tvHost) }
        return local.first(where: { $0.nowPlaying != nil }) ?? local.first
    }

    func shouldOpenApp(for session: JellyfinSession?) -> Bool {
        guard let tvHost, session?.nowPlaying == nil else { return false }
        return selectedClient == nil || session?.isAt(tvHost) == true
    }
}

extension JellyfinSession {
    var destinationID: String { deviceID.map { "device:" + $0 } ?? "session:" + id }
}
