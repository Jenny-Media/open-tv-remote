import Testing
import Foundation
@testable import JoystickCore

struct PlexPlaybackTests {
    private let now = ContinuousClock.now
    private let player = "living-room"

    private func active(_ item: String? = "42", queue: Int? = 123, paused: Bool = false,
                        position: Int64 = 60) -> PlexPlaybackRead {
        .active(.init(queueID: queue, itemID: item, isPaused: paused, positionTicks: position * .ticksPerSecond))
    }

    @Test(arguments: [false, true])
    func newerSparseReadCannotAuthorizeStopAgainstDifferentEpisode(sparseArrivesFirst: Bool) throws {
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        let presented = try #require(playback.controls(on: player))
        let changed = active("43")
        let sparse = active(nil)
        let changeStart = now + .seconds(1)
        let sparseStart = now + .seconds(2)
        if sparseArrivesFirst {
            playback.observe(sparse, on: player, started: sparseStart)
            playback.observe(changed, on: player, started: changeStart)
        } else {
            playback.observe(changed, on: player, started: changeStart)
            playback.observe(sparse, on: player, started: sparseStart)
        }
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: changed) == nil)
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: sparse) == nil)
        let generic = try #require(playback.controls(on: player))
        #expect(generic.snapshot.itemID == nil)
        #expect(generic.positionTicks == nil)
        #expect(playback.command(.stop, seekBy: nil, for: generic, checked: sparse) == .stop)
    }

    @Test(arguments: [false, true])
    func genericControlsRejectReplacementIdentityFromAnOlderRead(changesQueue: Bool) throws {
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        let sparse = active(nil, queue: changesQueue ? nil : 123)
        playback.observe(sparse, on: player, started: now + .seconds(1))
        let presented = try #require(playback.controls(on: player))
        let replacement = changesQueue ? active(queue: 456) : active("43")

        // The later poll publishes first and leaves the button generic.
        playback.observe(sparse, on: player, started: now + .seconds(3))
        playback.observe(replacement, on: player, started: now + .seconds(2))
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: replacement) == nil)
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: sparse) == nil)

        playback.observe(replacement, on: player, started: now + .seconds(4))
        let current = try #require(playback.controls(on: player))
        #expect(playback.command(.stop, seekBy: nil, for: current, checked: replacement) == .stop)
    }

    @Test(arguments: [false, true], [false, true])
    func delayedConflictingPollInvalidatesPendingStop(generic: Bool, changesQueue: Bool) throws {
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        let checked = generic ? active(nil, queue: nil) : active()
        playback.observe(checked, on: player, started: now + .seconds(1))
        let presented = try #require(playback.controls(on: player))
        let pollStarted = now + .seconds(2)
        playback.observe(checked, on: player, started: now + .seconds(3))
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: checked) == .stop)

        let replacement = changesQueue ? active(queue: 456) : active("43")
        playback.observe(replacement, on: player, started: pollStarted)
        #expect(!playback.permits(presented, checked: checked))
        #expect(playback.controls(on: player)?.snapshot == presented.snapshot)

        playback.observe(replacement, on: player, started: now + .seconds(4))
        let updated = try #require(playback.controls(on: player))
        #expect(playback.command(.stop, seekBy: nil, for: updated, checked: replacement) == .stop)
    }

    @Test func delayedIdentityFromTheCommandCheckCanExposeAConflictingPoll() throws {
        var playback = PlexPlayback()
        let sparse = active(nil, queue: nil)
        playback.observe(sparse, on: player, started: now)
        let presented = try #require(playback.controls(on: player))

        playback.observe(sparse, on: player, started: now + .seconds(3))
        let checked = active()
        playback.observe(checked, on: player, started: now + .seconds(2))
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: checked) == .stop)

        playback.observe(active("43"), on: player, started: now + .seconds(1))
        #expect(!playback.permits(presented, checked: checked))
    }

    @Test(arguments: [PlexPlaybackRead.stopped(queueID: 123), .differentServer])
    func keepsConfirmedActivityThroughMissingTimelineMetadata(read: PlexPlaybackRead) {
        var playback = PlexPlayback()
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: false, at: now) == nil)
        playback.observe(active(nil, queue: nil), on: player, started: now)
        #expect(playback.controls(on: player) != nil)
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: false, at: now) == true)

        let firstUnavailable = now + .seconds(1)
        playback.observe(.unavailable, on: player, started: firstUnavailable)
        #expect(playback.controls(on: player) == nil)
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: false, at: firstUnavailable) == true)

        playback.observe(read, on: player, started: now + .seconds(2))
        let secondUnavailable = now + .seconds(3)
        playback.observe(.unavailable, on: player, started: secondUnavailable)
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: true, at: secondUnavailable) == false)
        #expect(playback.confirmedActivity(on: "another-player", listedAsPlaying: false, at: secondUnavailable) == nil)

        let recovered = now + .seconds(4)
        playback.observe(active(), on: player, started: recovered)
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: false, at: recovered) == true)
        playback.forgetObservation(at: now + .seconds(5))
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: false, at: now + .seconds(5)) == nil)
    }

    @Test func expiresUnlistedPlaybackAfterRepeatedUnavailableReads() {
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        playback.observe(.unavailable, on: player, started: now + .seconds(5))
        let withinGrace = now + .seconds(14)
        playback.observe(.unavailable, on: player, started: withinGrace)
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: false, at: withinGrace) == true)

        let expired = now + .seconds(15)
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: false, at: expired) == nil)
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: true, at: expired) == true)
        #expect(playback.controls(on: player) == nil)

        let recovered = now + .seconds(20)
        playback.observe(active(), on: player, started: recovered)
        playback.observe(.unavailable, on: player, started: recovered + .seconds(5))
        #expect(playback.confirmedActivity(on: player, listedAsPlaying: false, at: recovered + .seconds(5)) == true)
    }

    @Test(arguments: [PlexPlaybackRead.stopped(queueID: 123), .differentServer])
    func delayedStopOrForeignPlaybackInvalidatesPendingStop(read: PlexPlaybackRead) throws {
        var playback = PlexPlayback()
        let checked = active()
        playback.observe(checked, on: player, started: now)
        let presented = try #require(playback.controls(on: player))
        playback.observe(checked, on: player, started: now + .seconds(2))
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: checked) == .stop)
        playback.observe(read, on: player, started: now + .seconds(1))
        #expect(!playback.permits(presented, checked: checked))
    }

    @Test func readStartedBeforeResetCannotInvalidateTheCurrentTap() throws {
        var playback = PlexPlayback()
        playback.forgetObservation(at: now + .seconds(2))
        let checked = active("43")
        playback.observe(checked, on: player, started: now + .seconds(3))
        let presented = try #require(playback.controls(on: player))
        playback.observe(active(), on: player, started: now + .seconds(1))
        #expect(playback.permits(presented, checked: checked))
    }

    @Test(arguments: [PlexPlaybackRead.unavailable, .differentServer])
    func timeoutAndForeignPlaybackCannotRestoreOldControls(read: PlexPlaybackRead) throws {
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        let presented = try #require(playback.controls(on: player))
        playback.observe(active("43"), on: player, started: now + .seconds(1))
        playback.observe(read, on: player, started: now + .seconds(2))
        #expect(playback.controls(on: player) == nil)
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: read) == nil)
    }

    @Test func oldTapCannotControlReplacementQueueWithSameEpisode() throws {
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        let presented = try #require(playback.controls(on: player))
        let replacement = active(queue: 456)
        playback.observe(replacement, on: player, started: now + .seconds(1))
        #expect(playback.command(.next, seekBy: nil, for: presented, checked: replacement) == nil)
        let current = try #require(playback.controls(on: player))
        #expect(playback.command(.next, seekBy: nil, for: current, checked: replacement) == .next)
    }

    @Test func olderActiveReadDoesNotUndoAStopAndLaterManualPlaybackCanRecover() throws {
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        let presented = try #require(playback.controls(on: player))
        playback.beginPlay(on: player, at: now + .seconds(1))
        playback.observe(active(), on: player, started: now + .seconds(2))
        #expect(playback.controls(on: player) == nil)
        playback.endPlay()
        playback.observe(active("43", queue: 456), on: player, started: now + .seconds(3))
        playback.observe(.stopped(queueID: 456), on: player, started: now + .seconds(4))
        playback.observe(active("43", queue: 456), on: player, started: now + .seconds(3))
        #expect(playback.controls(on: player) == nil)
        #expect(!playback.isUpdating(on: player))
        let manual = active(nil, queue: nil)
        playback.observe(manual, on: player, started: now + .seconds(5))
        let current = try #require(playback.controls(on: player))
        #expect(current.positionTicks == nil)
        #expect(playback.command(.next, seekBy: nil, for: current, checked: manual) == .next)
        #expect(playback.command(.seek, seekBy: 30, for: current, checked: manual) == nil)
        #expect(playback.command(.stop, seekBy: nil, for: presented, checked: manual) == nil)
    }

    @Test func safeOverlapUsesTheNewestPositionWithoutFlippingPauseIntent() throws {
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        let presented = try #require(playback.controls(on: player))
        let older = active(position: 60)
        let newer = active(position: 100)
        playback.observe(newer, on: player, started: now + .seconds(2))
        playback.observe(older, on: player, started: now + .seconds(1))
        #expect(playback.command(.playPause, seekBy: nil, for: presented, checked: older) == .pause)
        #expect(playback.command(.seek, seekBy: 30, for: presented, checked: older) == .seek(130 * .ticksPerSecond))
        let paused = active(paused: true)
        playback.observe(paused, on: player, started: now + .seconds(3))
        #expect(playback.command(.playPause, seekBy: nil, for: presented, checked: paused) == nil)
        let current = try #require(playback.controls(on: player))
        #expect(playback.command(.playPause, seekBy: nil, for: current, checked: paused) == .resume)
    }

    @Test func serverListingNamesOnlyAnEpisodeThatTheReceiverIdentifies() throws {
        let listing = try JSONDecoder().decode(WatchItem.self, from: Data("""
            {"Id":"42","Name":"Episode","Type":"Episode"}
            """.utf8))
        var playback = PlexPlayback()
        playback.observe(active(), on: player, started: now)
        let verified = try #require(playback.controls(on: player))
        #expect(verified.verifiedItem(in: listing)?.id == "42")
        playback.observe(active("43"), on: player, started: now + .seconds(1))
        let other = try #require(playback.controls(on: player))
        #expect(other.verifiedItem(in: listing) == nil)
        playback.observe(active(nil), on: player, started: now + .seconds(2))
        let generic = try #require(playback.controls(on: player))
        #expect(generic.verifiedItem(in: listing) == nil)
        #expect(generic.positionTicks == nil)
    }
}
