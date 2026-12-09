import XCTest

final class WatchPlaybackUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app.terminate()
    }

    func testPlaybackControlsStayAvailableInPlexAndJellyfinLibraries() {
        for (provider, show) in [("plex", "Northbound"), ("jellyfin", "Signal Fires")] {
            openLibrary(provider: provider)
            let pause = app.buttons.matching(identifier: "Pause").firstMatch
            XCTAssertTrue(pause.waitForExistence(timeout: 8))
            XCTAssertTrue(pause.isHittable)
            let grid = element("watchLibraryGrid")
            XCTAssertTrue(grid.exists)
            XCTAssertFalse(grid.frame.intersects(pause.frame))
            let placement = ProcessInfo.processInfo.environment["OPEN_REMOTE_WATCH_EXPECTED_PLACEMENT"]
            if placement == "split" || placement == "book" {
                XCTAssertTrue(element("watchNowPlayingPanel").isHittable)
                XCTAssertTrue(grid.frame.maxX <= pause.frame.minX || pause.frame.maxX <= grid.frame.minX)
            } else if placement == "compact" {
                XCTAssertTrue(element("watchMiniPlayer").isHittable)
                XCTAssertGreaterThan(pause.frame.minY, grid.frame.maxY)
            }
            capture("\(provider)-grid")
            pause.tap()
            let play = app.buttons.matching(identifier: "Play").firstMatch
            XCTAssertTrue(play.waitForExistence(timeout: 5))
            play.tap()
            XCTAssertTrue(pause.waitForExistence(timeout: 5))
            button(containing: show, inside: grid).tap()
            let episodes = element("watchEpisodeList")
            XCTAssertTrue(episodes.waitForExistence(timeout: 5))
            XCTAssertTrue(pause.isHittable)

            let episode = button(containing: "Last Light", inside: episodes)
            XCTAssertTrue(episode.waitForExistence(timeout: 5))
            episode.tap()

            XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 10))
            capture("\(provider)-episodes")
            back()
            XCTAssertTrue(grid.waitForExistence(timeout: 5))
            XCTAssertTrue(pause.isHittable)
            app.terminate()
        }
    }

    func testPlaybackFailureStaysWithPlaybackControls() {
        openLibrary(provider: "plex")
        button(containing: "After the Rain").tap()
        let message = app.buttons["Dismiss Plex message"]
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        XCTAssertTrue(message.isHittable)
        let pause = app.buttons.matching(identifier: "Pause").firstMatch
        XCTAssertTrue(pause.isHittable)
        XCTAssertFalse(pause.frame.intersects(message.frame))
        capture("plex-playback-error")
        message.tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
        XCTAssertTrue(button(containing: "Northbound", inside: element("watchLibraryGrid")).isHittable)
    }

    func testJellyfinRokuShowsManualPlaybackAndCanChooseAnotherPlayer() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", additionalArguments: [
            "-demoRokuPlayer", "YES", "-jellyfin.explicitTargets.v3", "{}"
        ])
        let notice = element("watchRokuPlaybackNotice")
        let openButtons = app.buttons.matching(identifier: "watchOpenJellyfinOnRoku")
        let grid = element("watchLibraryGrid")
        capture("roku-jellyfin-manual-playback")
        XCTAssertTrue(notice.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(openButtons.allElementsBoundByIndex.contains(where: \.isHittable), app.debugDescription)
        XCTAssertFalse(button(containing: "After the Rain", inside: grid).exists)

        button(containing: "Signal Fires", inside: grid).tap()
        let episodes = element("watchEpisodeList")
        XCTAssertTrue(episodes.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.exists)
        XCTAssertFalse(episodes.buttons["Shuffle"].exists)
        let open = episodes.buttons["watchOpenJellyfinOnRoku"]
        XCTAssertTrue(open.isHittable)
        open.tap()
        XCTAssertFalse(app.staticTexts["Opening Jellyfin on the TV…"].exists)

        let alternate = episodes.descendants(matching: .any)["watchChooseAlternatePlayer"].firstMatch
        XCTAssertTrue(alternate.isHittable)
        alternate.tap()
        let player = app.buttons["Living Room TV"]
        XCTAssertTrue(player.waitForExistence(timeout: 5), app.debugDescription)
        player.tap()
        XCTAssertTrue(notice.waitForNonExistence(timeout: 5))
        XCTAssertTrue(episodes.buttons["Shuffle"].isHittable)
        button(containing: "Last Light", inside: episodes).tap()
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 10))

        element("watchOpenPlaybackControls").tap()
        element("watchPlaybackPlayerPicker").tap()
        app.buttons["Use selected TV"].firstMatch.tap()
    }

    func testJellyfinAcknowledgementKeepsActivePlexControls() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinAcceptedWithoutPlayback")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(app.staticTexts["Play request sent"].waitForExistence(timeout: 5))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        XCTAssertFalse(playingTitle(containing: "Last Light").exists)
        capture("plex-controls-after-jellyfin-receipt")

        let warning = app.staticTexts["Couldn't confirm playback. Check your selected Jellyfin player before trying again."]
        XCTAssertTrue(warning.waitForExistence(timeout: 50))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        XCTAssertFalse(playingTitle(containing: "Last Light").exists)
        capture("plex-controls-after-jellyfin-timeout")
    }

    func testJellyfinObservedPlaybackThenTakesOverPlexControls() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinDelayedPlayback")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(app.staticTexts["Play request sent"].waitForExistence(timeout: 5))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 15))
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
        capture("jellyfin-controls-after-observed-playback")
    }

    func testJellyfinCanTakeOverPlexControlsAfterLosingTheReceipt() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinLostReceipt")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 12))
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
        let warning = app.staticTexts["Couldn't confirm delivery. Check the selected player before trying again."]
        XCTAssertFalse(warning.exists)
        capture("jellyfin-controls-after-lost-receipt")
    }

    func testJellyfinRestartCanTakeOverPlexControls() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinRestartedItem")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Low Tide", inside: element("watchEpisodeList")).tap()
        let jellyfinDock = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                                             "watchOpenPlaybackControls", "Jellyfin", "Low Tide")).firstMatch
        XCTAssertTrue(jellyfinDock.waitForExistence(timeout: 12))
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
    }

    func testShortJellyfinRestartTakesOverPlexControls() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinShortRestart")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Low Tide", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 12))
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
    }

    func testJellyfinRestartObservedBeforeReceiptTakesOverPlexControls() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinRestartBeforeReceipt")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Low Tide", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 15))
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
        capture("jellyfin-controls-after-delayed-receipt")
    }

    func testJellyfinRevertedTitleKeepsPlexControlsAfterReceipt() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinTitleRevertsBeforeReceipt")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()

        let receipt = app.staticTexts["Play request sent"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 15))
        XCTAssertTrue(receipt.waitForNonExistence(timeout: 6))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        XCTAssertFalse(playingTitle(containing: "Signal Fires").exists)
    }

    func testRejectedJellyfinPlayKeepsPlexControlsUntilPlaybackStops() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinRejectedWithUnrelatedPlayback", additionalArguments: [
            "-jellyfin.explicitTargets.v3", "{}", "-plex.explicitTargets.v1", "{}"
        ])
        XCTAssertTrue(playingTitle(containing: "Northbound").waitForExistence(timeout: 10))
        button(containing: "Signal Fires", inside: element("watchLibraryGrid")).tap()
        let episodes = element("watchEpisodeList")
        XCTAssertTrue(episodes.waitForExistence(timeout: 6))
        button(containing: "Last Light", inside: episodes).tap()

        let failure = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No Jellyfin player is available"))
        XCTAssertTrue(failure.firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        XCTAssertFalse(playingTitle(containing: "Onward").exists)

        element("watchOpenPlaybackControls").tap()
        let stop = app.buttons["Stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()
        XCTAssertTrue(playingTitle(containing: "Onward").waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
    }

    func testRejectedRokuJellyfinPlayerIsHiddenFromPlaybackPicker() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinRejectedRokuPlayer", additionalArguments: [
            "-demoRokuPlayer", "YES", "-jellyfin.explicitTargets.v3", "{}"
        ])
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(element("watchRokuPlaybackNotice").waitForExistence(timeout: 6))
        element("watchOpenPlaybackControls").tap()
        element("watchPlaybackPlayerPicker").tap()

        XCTAssertTrue(app.buttons["watchChoosePlayback-demo-plex"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["watchChoosePlayback-demo-jellyfin"].exists)
    }

    func testJellyfinControlsFollowTheReceiverWhenAnotherSessionAppearsFirst() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinSiblingAppears")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 12))
        XCTAssertFalse(playingTitle(containing: "Onward").exists)
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
    }

    func testSlowJellyfinPlaybackTakesOverAfterLeavingWatch() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinSlowPlayback")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(app.staticTexts["Play request sent"].waitForExistence(timeout: 5))
        app.buttons["Remote"].tap()
        // Return after the request's confirmation window so the Watch poll cannot rescue the handoff.
        Thread.sleep(forTimeInterval: 46)
        app.buttons["Watch"].tap()
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 8))
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
    }

    func testJellyfinShuffleCanConfirmTheCurrentEpisodeRestart() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinRestartedItem")
        try openJellyfinEpisodeListWithPlexControls()
        element("watchEpisodeList").buttons["Shuffle"].tap()
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 12))
        XCTAssertFalse(playingTitle(containing: "Northbound").exists)
    }

    func testDifferentJellyfinAccountKeepsActivePlexControls() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinDifferentAccount")
        element("watchOpenPlaybackControls").tap()
        element("watchPlaybackPlayerPicker").tap()
        let jellyfin = app.buttons.matching(identifier: "watchChoosePlayback-demo-jellyfin").firstMatch
        XCTAssertTrue(jellyfin.waitForExistence(timeout: 6))
        jellyfin.tap()
        XCTAssertTrue(jellyfin.waitForNonExistence(timeout: 6))
        try XCTUnwrap(app.buttons.matching(identifier: "Done").allElementsBoundByIndex.first(where: \.isHittable)).tap()

        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        XCTAssertTrue(app.staticTexts["Play request sent"].waitForExistence(timeout: 5))
        let unavailable = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Living Room TV unavailable")).firstMatch
        XCTAssertFalse(unavailable.waitForExistence(timeout: 7))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        capture("plex-controls-after-other-jellyfin-account")
    }

    private func openJellyfinEpisodeListWithPlexControls() throws {
        element("watchOpenPlaybackControls").tap()
        choosePlayer("demo-plex", label: "Plex · Living Room TV")
        try XCTUnwrap(app.buttons.matching(identifier: "Done").allElementsBoundByIndex.first(where: \.isHittable)).tap()
        XCTAssertTrue(playingTitle(containing: "Northbound").waitForExistence(timeout: 10))
        button(containing: "Signal Fires", inside: element("watchLibraryGrid")).tap()
        XCTAssertTrue(element("watchEpisodeList").waitForExistence(timeout: 5))
    }

    func testJellyfinLostRestartIsUnconfirmedEvenWhenTheEpisodeIsAlreadyPlaying() {
        openLibrary(provider: "jellyfin", scenario: "jellyfinLostRestart")
        let currentTitle = playingTitle(containing: "Low Tide")
        XCTAssertTrue(currentTitle.waitForExistence(timeout: 8))
        button(containing: "Signal Fires", inside: element("watchLibraryGrid")).tap()
        let episodes = element("watchEpisodeList")
        XCTAssertTrue(episodes.waitForExistence(timeout: 5))
        button(containing: "Low Tide", inside: episodes).tap()
        let message = app.staticTexts["Couldn't confirm delivery. Check the selected player before trying again."]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(currentTitle.exists)
    }

    func testBookCanSelectEitherActivePlayer() throws {
        try requirePlacement("book")
        openLibrary(provider: "plex")
        let picker = element("watchPlaybackPlayerPicker")
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(playingTitle(containing: "Northbound").waitForExistence(timeout: 5))
        choosePlayer("demo-jellyfin", label: "Jellyfin · Living Room TV")
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "Pause").firstMatch.isEnabled)
        app.buttons["Remote"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        app.buttons["Watch"].tap()
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 5))
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        choosePlayer("demo-plex", label: "Plex · Living Room TV")
        XCTAssertTrue(playingTitle(containing: "Northbound").waitForExistence(timeout: 5))
    }

    func testCompactPlaybackControlsCanChangePlayer() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex")
        element("watchOpenPlaybackControls").tap()
        choosePlayer("demo-jellyfin", label: "Jellyfin · Living Room TV")
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(element("watchLibraryGrid").isHittable)
        XCTAssertTrue(playingTitle(containing: "Signal Fires").isHittable)
    }

    func testBookKeepsJellyfinControlsWhileAnIdlePlexPlayerFails() throws {
        try requirePlacement("book")
        openLibrary(provider: "plex", scenario: "plexIdle")
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 5))
        button(containing: "After the Rain").tap()
        XCTAssertTrue(app.buttons["Dismiss Plex message"].waitForExistence(timeout: 5))
        XCTAssertTrue(playingTitle(containing: "Signal Fires").isHittable)
        XCTAssertTrue(app.buttons.matching(identifier: "Pause").firstMatch.isEnabled)
    }

    func testPlexAcknowledgmentBridgesDelayedPlaybackMetadata() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex", scenario: "delayedPlayback")
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let episode = button(containing: "Last Light", inside: element("watchEpisodeList"))
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        episode.tap()

        let confirmation = app.staticTexts["Playing Last Light"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 12))
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 3))
    }

    func testPlexDoesNotRestoreOldControlsWhenConfirmationExpires() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex", scenario: "veryDelayedPlayback")
        let oldTitle = playingTitle(containing: "Northbound — S1 · E1 · Low Tide")
        XCTAssertTrue(oldTitle.waitForExistence(timeout: 5))
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let episode = button(containing: "Last Light", inside: element("watchEpisodeList"))
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        episode.tap()

        let confirmation = app.staticTexts["Playing Last Light"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 13))
        XCTAssertFalse(oldTitle.exists)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        // The fixture delays the listing by 16 seconds, followed by the next polling interval.
        XCTAssertTrue(playingTitle(containing: "Northbound — S1 · E2 · Last Light").waitForExistence(timeout: 23))
    }

    func testPlaybackFeedbackKeepsThePlayerThatReceivedPlay() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex", scenario: "plexTargetChanges")
        button(containing: "After the Rain", inside: element("watchLibraryGrid")).tap()

        XCTAssertTrue(app.buttons["Dismiss Plex message"].waitForExistence(timeout: 5))
        app.buttons["Remote"].tap()
        XCTAssertTrue(app.buttons["Dismiss Plex message"].isHittable)
        XCTAssertTrue(app.staticTexts["watchPlaybackFeedbackTarget"].label.contains("Living Room TV"))
        app.buttons["Watch"].tap()
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 8), app.debugDescription)
        let target = app.staticTexts["watchPlaybackFeedbackTarget"]
        XCTAssertTrue(target.exists)
        XCTAssertTrue(target.label.contains("Living Room TV"))
    }

    func testSwitchingToRemoteDismissesTheWatchSearchKeyboard() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex")
        app.textFields["watchLibrarySearch"].tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        app.buttons["Remote"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
    }

    func testPlexReplayExposesResumeWhenThePlayerReportsPaused() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex", scenario: "pausedReplay")
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let episode = button(containing: "Low Tide", inside: element("watchEpisodeList"))
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        episode.tap()
        let play = app.buttons.matching(identifier: "Play").firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertTrue(play.isEnabled)
    }

    func testPlexCanResumeWhileTheSessionListingIsSlow() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex", scenario: "slowPlexListingAfterPause")
        let pause = app.buttons["Pause"].firstMatch
        XCTAssertTrue(pause.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        pause.tap()

        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(play.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
    }

    func testPlexKeepsBasicControlsAfterAdvancingWithoutAnEpisodeID() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex", scenario: "itemlessTimeline")
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let first = button(containing: "Low Tide", inside: element("watchEpisodeList"))
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()

        element("watchOpenPlaybackControls").tap()
        let panel = element("watchNowPlayingPanel")
        let next = panel.buttons["Next episode"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(panel.staticTexts["watchGenericPlaybackTitle"].exists)
        next.tap()
        let play = panel.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertTrue(play.isEnabled)
        XCTAssertTrue(panel.staticTexts["watchGenericPlaybackTitle"].exists)
        XCTAssertFalse(playingTitle(containing: "Last Light").exists)
        let seek = panel.buttons["Forward 30 seconds"]
        XCTAssertTrue(seek.exists)
        XCTAssertFalse(seek.isEnabled)
    }

    func testPlexRecoversWhenTheRequestedEpisodeNeverAppearsInTheListing() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex", scenario: "itemlessAdvanceBeforeListing")
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let requested = button(containing: "Last Light", inside: element("watchEpisodeList"))
        XCTAssertTrue(requested.waitForExistence(timeout: 5))
        requested.tap()

        element("watchOpenPlaybackControls").tap()
        let panel = element("watchNowPlayingPanel")
        XCTAssertTrue(panel.staticTexts["watchGenericPlaybackTitle"].waitForExistence(timeout: 8))
        XCTAssertTrue(panel.buttons["Pause"].waitForExistence(timeout: 5))
        XCTAssertTrue(panel.buttons["Pause"].isEnabled)
        XCTAssertFalse(playingTitle(containing: "Onward").exists)
        let seek = panel.buttons["Forward 30 seconds"]
        XCTAssertTrue(seek.exists)
        XCTAssertFalse(seek.isEnabled)
    }

    func testBookDoesNotRestoreTheFirstPlayersStaleControls() throws {
        try requirePlacement("book")
        openLibrary(provider: "plex", scenario: "switchPlayers")
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let episode = button(containing: "Last Light", inside: element("watchEpisodeList"))
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        episode.tap()
        XCTAssertTrue(app.staticTexts["Playing Last Light"].waitForExistence(timeout: 5))
        choosePlayer("demo-plex-other", label: "Plex · Other Plex Player")
        XCTAssertTrue(element("watchPlaybackPlayerPicker").label.contains("Other Plex Player"))
        episode.tap()
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 5))

        choosePlayer("demo-plex", label: "Plex · Living Room TV")
        XCTAssertTrue(app.staticTexts["watchGenericPlaybackTitle"].waitForExistence(timeout: 5))
        XCTAssertFalse(playingTitle(containing: "Low Tide").exists)
        XCTAssertTrue(app.buttons["Pause"].isEnabled)
        XCTAssertFalse(app.buttons["Forward 30 seconds"].isEnabled)
    }

    func testLibrarySupportsEdgeBackSwipe() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(element("watchLibraryGrid").waitForNonExistence(timeout: 5))
        XCTAssertTrue(button(containing: "Demo Library").waitForExistence(timeout: 5))
    }

    func testWatchRefreshesPlaybackBeforeTheSlowLibraryOnReturn() throws {
        try requirePlacement("compact")
        launch(provider: "plex", scenario: "staleSession")
        let pause = app.buttons.matching(identifier: "Pause").firstMatch
        let play = app.buttons.matching(identifier: "Play").firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        XCTAssertTrue(pause.isEnabled)
        app.buttons["Remote"].tap()
        let switchedToRemote = NSPredicate(format: "hittable == false")
        let transition = XCTNSPredicateExpectation(predicate: switchedToRemote, object: pause)
        XCTAssertEqual(XCTWaiter.wait(for: [transition], timeout: 5), .completed)
        app.buttons["Watch"].tap()
        XCTAssertFalse(pause.exists && pause.isEnabled)
        XCTAssertTrue(play.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(play.isEnabled)
    }

    func testFixtureSeriesCanBePinnedForTheCurrentRun() throws {
        try requirePlacement("compact")
        openLibrary(provider: "plex")
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let pin = app.buttons["Pin to Watch"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        pin.tap()
        XCTAssertTrue(app.buttons["Unpin"].waitForExistence(timeout: 5))
        back()
        back()
        XCTAssertTrue(element("watchLibraryGrid").waitForNonExistence(timeout: 5))
        let pinned = app.staticTexts["PINNED IN PLEX"]
        if !pinned.isHittable { app.swipeDown() }
        XCTAssertTrue(pinned.waitForExistence(timeout: 5))
    }

    func testBookSearchKeepsItsQueryWhenTheKeyboardOpens() throws {
        try requirePlacement("book")
        openLibrary(provider: "plex")
        let search = app.textFields["watchLibrarySearch"]
        XCTAssertTrue(search.isHittable)
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        search.typeText("North")
        search.typeText("bound")
        XCTAssertEqual(search.value as? String, "Northbound")
        let grid = element("watchLibraryGrid")
        XCTAssertTrue(button(containing: "Northbound", inside: grid).waitForExistence(timeout: 4))
        XCTAssertTrue(button(containing: "After the Rain", inside: grid).waitForNonExistence(timeout: 4))
        app.buttons["watchClearSearch"].tap()
        XCTAssertTrue(button(containing: "After the Rain", inside: grid).waitForExistence(timeout: 4))
    }

    func testDuoRotationKeepsTheOpenWatchLibraryInBounds() throws {
        try requirePlacement("book")
        let device = XCUIDevice.shared
        // The partially open Duo's inner display reports a different interface orientation.
        addTeardownBlock { device.orientation = .portrait }
        device.orientation = .portrait
        openLibrary(provider: "jellyfin")
        let playback = element("watchNowPlayingPanel")
        let search = app.textFields["watchLibrarySearch"]
        XCTAssertTrue(playback.waitForExistence(timeout: 5))

        device.orientation = .landscapeLeft
        let miniPlayer = element("watchOpenPlaybackControls")
        XCTAssertTrue(miniPlayer.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Watch"].isSelected)
        capture("duo-watch-after-book-to-tabletop")

        let searchFrame = search.frame
        let window = app.windows.firstMatch.frame
        XCTAssertLessThan(window.width, window.height)
        // Allow for the system toolbar inset while ruling out a partial page.
        XCTAssertEqual(searchFrame.midX, window.midX, accuracy: 48)
        XCTAssertGreaterThanOrEqual(searchFrame.minX, window.minX)
        XCTAssertLessThanOrEqual(searchFrame.maxX, window.maxX)
        XCTAssertGreaterThan(searchFrame.width, window.width * 0.75)
        XCTAssertTrue(search.isHittable)
        XCTAssertFalse(app.buttons["OK"].isHittable)
        XCTAssertTrue(miniPlayer.isHittable)

        device.orientation = .portrait
        XCTAssertTrue(playback.waitForExistence(timeout: 5))
        XCTAssertTrue(search.isHittable)
        XCTAssertTrue(app.buttons["Watch"].isSelected)
    }

    func testJellyfinSavedReceiverSurvivesSessionRenewal() throws {
        try requirePlacement("compact")
        launch(provider: "jellyfin", scenario: "jellyfinSessionRenews")
        XCTAssertTrue(playingTitle(containing: "Low Tide").waitForExistence(timeout: 10))
        element("watchOpenPlaybackControls").tap()
        element("watchPlaybackPlayerPicker").tap()
        let original = app.buttons.matching(identifier: "watchChoosePlayback-demo-jellyfin").firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 6))
        original.tap()
        XCTAssertTrue(original.waitForNonExistence(timeout: 6))
        try XCTUnwrap(app.buttons.matching(identifier: "Done").allElementsBoundByIndex.first(where: \.isHittable)).tap()

        let library = button(containing: "Demo Library")
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        if !library.isHittable { app.swipeUp() }
        library.tap()
        let grid = element("watchLibraryGrid")
        XCTAssertTrue(grid.waitForExistence(timeout: 6))
        button(containing: "Signal Fires", inside: grid).tap()
        let episodes = element("watchEpisodeList")
        XCTAssertTrue(episodes.waitForExistence(timeout: 6))
        button(containing: "Last Light", inside: episodes).tap()

        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 10))
        capture("saved-jellyfin-receiver-after-session-renewal")
    }

    private func requirePlacement(_ placement: String) throws {
        guard ProcessInfo.processInfo.environment["OPEN_REMOTE_WATCH_EXPECTED_PLACEMENT"] == placement else {
            throw XCTSkip("This flow requires the \(placement) layout.")
        }
    }

    private func back() {
        app.buttons["watchLibraryBack"].tap()
    }

    private func choosePlayer(_ id: String, label: String) {
        element("watchPlaybackPlayerPicker").tap()
        let option = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "watchChoosePlayback-\(id)", label
        )).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), app.debugDescription)
        option.tap()
    }

    private func launch(provider: String, scenario: String? = nil, additionalArguments: [String] = []) {
        app.launchArguments = [
            "-demo", "-demoWatchLibrary", "YES", "-watch.browseProvider", provider,
            "-page", "1", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        if let scenario { app.launchArguments += ["-demoWatchScenario", scenario] }
        app.launchArguments += additionalArguments
        app.launch()
    }

    private func playingTitle(containing title: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "(identifier == %@ OR identifier == %@) AND (label CONTAINS %@)",
                                  "watchPlayingTitle", "watchOpenPlaybackControls", title))
            .firstMatch
    }

    private func openLibrary(provider: String, scenario: String? = nil, additionalArguments: [String] = []) {
        launch(provider: provider, scenario: scenario, additionalArguments: additionalArguments)
        let library = button(containing: "Demo Library")
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        if !library.isHittable { app.swipeUp() }
        library.tap()
        XCTAssertTrue(element("watchLibraryGrid").waitForExistence(timeout: 5))
    }

    private func capture(_ name: String) {
        guard ProcessInfo.processInfo.environment["OPEN_REMOTE_WATCH_SCREENSHOTS"] == "1" else { return }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func button(containing name: String, inside container: XCUIElement? = nil) -> XCUIElement {
        (container ?? app).buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }
}
