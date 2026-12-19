import XCTest

final class WatchPlaybackUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app.terminate()
    }

    func testIdleWatchKeepsDestinationAvailableFromTheLibrary() {
        launch(provider: "plex", scenario: "plexIdle", additionalArguments: ["-padMode", "standard"])
        let library = button(containing: "Demo Library")
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        let picker = element("watchPlaybackPlayerPicker")
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(picker.label, "Playback destination")
        XCTAssertFalse(element("watchNowPlayingPanel").exists)
        XCTAssertFalse(element("watchMiniPlayer").exists)
        XCTAssertFalse(app.staticTexts["Nothing playing"].exists)
        capture("idle-watch")
        if !library.isHittable { app.swipeUp() }
        library.tap()
        XCTAssertTrue(element("watchLibraryGrid").waitForExistence(timeout: 5))
        XCTAssertTrue(picker.isHittable)
        let close = app.buttons["watchReturnToRemote"]
        let back = app.buttons["watchLibraryBack"]
        XCTAssertTrue(back.isHittable)
        XCTAssertTrue(close.isHittable)
        XCTAssertEqual(close.label, "Close Watch")
        XCTAssertGreaterThanOrEqual(close.frame.minX, picker.frame.maxX)
        XCTAssertEqual(close.frame.midY, back.frame.midY, accuracy: 2)
        capture("watch-library")
        picker.tap()
        let target = element("watchCurrentDestination")
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertTrue(target.label.contains("Plex"))
        capture("destination")
        app.buttons["watchChoosePlayback-demo-jellyfin"].tap()
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 8))
        XCTAssertTrue(element("watchLibraryGrid").isHittable)
        capture("playing")
        if element("watchOpenPlaybackControls").exists { element("watchOpenPlaybackControls").tap() }
        let stop = element("watchNowPlayingPanel").buttons["Stop"]
        XCTAssertTrue(stop.wait(for: \.isHittable, toEqual: true, timeout: 5))
        stop.tap()
        XCTAssertTrue(element("watchNowPlayingPanel").waitForNonExistence(timeout: 8))
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(picker.label, "Playback destination")
        // Stopping Jellyfin leaves the Plex library open.
        XCTAssertTrue((picker.value as? String)?.contains("Plex") == true)
        XCTAssertFalse(element("watchMiniPlayer").exists)
        XCTAssertTrue(element("watchLibraryGrid").isHittable)
    }

    func testIdleDestinationMatchesPlayWhenControllingAnotherProvider() {
        openLibrary(provider: "plex", scenario: "plexIdle", additionalArguments: [
            "-demoRokuPlayer", "YES", "-padMode", "standard", "-demoLayoutProfile", UUID().uuidString
        ])
        let picker = element("watchPlaybackPlayerPicker")
        picker.tap()
        let livingRoom = app.buttons["watchChoosePlayback-demo-plex"]
        XCTAssertTrue(livingRoom.waitForExistence(timeout: 5))
        livingRoom.tap()
        XCTAssertTrue(app.navigationBars["Playback destination"].waitForNonExistence(timeout: 5))
        picker.tap()
        // Leave Jellyfin controls on the selected Roku while browsing Plex.
        app.buttons["Use selected TV"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Playback destination"].waitForNonExistence(timeout: 5))
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let episode = button(containing: "Last Light", inside: element("watchEpisodeList"))
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        let expected = "Plex · Living Room TV"
        XCTAssertEqual(picker.value as? String, expected)
        picker.tap()
        let target = element("watchCurrentDestination")
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.label, expected)
        capture("plex-destination")
        app.buttons["Done"].tap()
        episode.tap()
        let feedback = app.staticTexts["watchPlaybackFeedbackTarget"]
        XCTAssertTrue(feedback.waitForExistence(timeout: 3))
        XCTAssertEqual(feedback.label, expected)
        capture("plex-playback")
    }

    func testIdleWatchWithJoystickInLandscape() throws {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = watchLandscapeOrientation
        launch(provider: "plex", scenario: "plexIdle", additionalArguments: [
            "-padMode", "eyesFree", "-demoLayoutProfile", UUID().uuidString
        ])
        try requireResizableWatch()
        let close = app.buttons["watchReturnToRemote"]
        let picker = element("watchPlaybackPlayerPicker")
        XCTAssertTrue(button(containing: "Demo Library").waitForExistence(timeout: 8))
        XCTAssertTrue(picker.isHittable)
        XCTAssertTrue(close.isHittable)
        XCTAssertEqual(close.label, "Close Watch")
        XCTAssertFalse(close.frame.intersects(picker.frame))
        XCTAssertTrue(app.buttons["eyesFreeBack"].isHittable)
        XCTAssertFalse(element("watchMiniPlayer").exists)
        capture("joystick-watch")
        let watch = app.buttons["remoteShortcut-watch"]
        if watch.exists {
            let row = [app.buttons["remoteMode-eyesFree"], watch, app.buttons["remoteToolsMenu"]]
            let frames = row.map(\.frame)
            XCTAssertTrue(watch.isSelected)
            watch.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertFalse(watch.isSelected)
            XCTAssertEqual(row.map(\.frame), frames)
            watch.tap()
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(watch.isSelected)
        }
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["eyesFreeBack"].isHittable)
    }

    private var watchLandscapeOrientation: UIDeviceOrientation {
        // The fully unfolded Duo has a landscape inner display when held upright.
        ProcessInfo.processInfo.environment["OPEN_REMOTE_DUO_POSTURE"] == "flat-landscape" ? .portrait : .landscapeLeft
    }

    func testWatchSeriesTitleFitsBesideOrBelowActions() throws {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = watchLandscapeOrientation
        openLibrary(provider: "plex", scenario: "plexIdle", additionalArguments: [
            "-padMode", "standard", "-demoLayoutProfile", UUID().uuidString
        ])
        try requireResizableWatch()
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        // The previous library page stays mounted for scroll restoration.
        let title = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "watchPageTitle", "Northbound"
        )).firstMatch
        let back = app.buttons["watchLibraryBack"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let toggle = app.buttons["watchToggleWidth"]
        let splitTitle = title.frame
        XCTAssertTrue(app.windows.firstMatch.frame.contains(splitTitle))
        XCTAssertGreaterThan(splitTitle.height, 0)
        if ProcessInfo.processInfo.environment["OPEN_REMOTE_DUO_POSTURE"] == "closed" {
            XCTAssertGreaterThanOrEqual(splitTitle.minY, back.frame.maxY)
        }
        for action in [back, toggle, app.buttons["watchReturnToRemote"], element("watchPlaybackPlayerPicker")] {
            XCTAssertTrue(action.isHittable)
            XCTAssertFalse(action.frame.intersects(splitTitle))
        }
        capture("series-side-by-side")
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Show Watch side by side", timeout: 5))
        XCTAssertGreaterThanOrEqual(splitTitle.width + 1, title.frame.width)
        XCTAssertTrue((back.frame.minY...back.frame.maxY).contains(title.frame.midY))
        capture("series-expanded")
    }

    private func requireResizableWatch() throws {
        let size = app.windows.firstMatch.frame.size
        try XCTSkipUnless(RemoteWindowLayout(size: size, division: nil).fitsSideBySideRemote &&
                          !app.buttons["bookSwapSides"].exists && !app.buttons["tabletopTVSelection"].exists,
                          "Requires a wide, flat landscape window.")
    }

    func testLandscapeWatchWidthIsIndependentOfRemote() throws {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = watchLandscapeOrientation
        let profile = UUID().uuidString
        let args = ["-padMode", "eyesFree", "-demoLayoutProfile", profile]
        launch(provider: "plex", scenario: "plexIdle", additionalArguments: args)
        try requireResizableWatch()
        let window = app.windows.firstMatch.frame
        let toggle = app.buttons["watchToggleWidth"]
        let close = app.buttons["watchReturnToRemote"]
        let backBar = app.buttons["eyesFreeBack"]
        let library = button(containing: "Demo Library")
        let picker = element("watchPlaybackPlayerPicker")
        func checkLayout(expanded: Bool, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
            XCTAssertEqual(toggle.label, expanded ? "Show Watch side by side" : "Expand Watch", file: file, line: line)
            XCTAssertTrue(close.isHittable, file: file, line: line)
            XCTAssertGreaterThanOrEqual(toggle.frame.width, 43.9, file: file, line: line)
            XCTAssertGreaterThanOrEqual(toggle.frame.height, 43.9, file: file, line: line)
            XCTAssertFalse(toggle.frame.intersects(close.frame), file: file, line: line)
            XCTAssertEqual(toggle.frame.midY, close.frame.midY, accuracy: 1, file: file, line: line)
            XCTAssertEqual(backBar.exists, !expanded, file: file, line: line)
            XCTAssertEqual(app.buttons["remoteToolsMenu"].exists, !expanded, file: file, line: line)
        }
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        checkLayout(expanded: false)
        XCTAssertTrue(picker.isHittable)
        XCTAssertTrue(backBar.isHittable)
        let remoteFrame = backBar.frame
        capture("side-by-side")
        toggle.tap()
        checkLayout(expanded: true)
        XCTAssertTrue(picker.isHittable)
        XCTAssertFalse(toggle.frame.intersects(picker.frame))
        capture("full-width")
        if !library.isHittable { app.swipeUp() }
        library.tap()
        let search = app.textFields["watchLibrarySearch"]
        XCTAssertTrue(element("watchLibraryGrid").waitForExistence(timeout: 5))
        let fullWidth = search.frame.width
        XCTAssertGreaterThan(fullWidth, window.width * 0.65)
        toggle.tap()
        checkLayout(expanded: false)
        XCTAssertEqual(backBar.frame, remoteFrame)
        XCTAssertLessThan(search.frame.width, fullWidth * 0.65)
        toggle.tap()
        checkLayout(expanded: true)
        XCTAssertEqual(search.frame.width, fullWidth, accuracy: 1)
        close.tap()
        XCTAssertTrue(backBar.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThan(backBar.frame.width, window.width * 0.65)
        app.buttons["remoteToolsMenu"].tap()
        app.collectionViews.buttons["Watch"].tap()
        checkLayout(expanded: true)
        XCTAssertTrue(search.isHittable)
        app.terminate()
        launch(provider: "plex", scenario: "plexIdle", additionalArguments: args)
        checkLayout(expanded: true)
        toggle.tap()
        checkLayout(expanded: false)
        close.tap()
        XCTAssertTrue(backBar.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThan(backBar.frame.width, window.width * 0.65)
    }

    func testLandscapeWatchFavoritesAndApps() throws {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = watchLandscapeOrientation
        app.launchArguments = ["-demo", "-page", "1", "-padMode", "eyesFree",
                               "-jellyfin.enabled", "NO", "-plex.enabled", "NO",
                               "-demoLayoutProfile", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        try requireResizableWatch()
        let toggle = app.buttons["watchToggleWidth"]
        let bar = app.buttons["eyesFreeBack"]
        let apps = app.buttons["All apps"]
        XCTAssertTrue(apps.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(bar.isHittable)
        let frame = bar.frame
        capture("favorites-side-by-side")
        toggle.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        XCTAssertTrue(apps.isHittable)
        capture("favorites-full-width")
        apps.tap()
        let done = app.buttons["closeRemoteTool"]
        let appsWidth = app.buttons["appsToggleWidth"]
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(bar.isHittable)
        XCTAssertEqual(appsWidth.label, "Expand TV Apps")
        appsWidth.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(bar.exists)
        toggle.tap()
        XCTAssertTrue(bar.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(bar.frame, frame)
        apps.tap()
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(appsWidth.label, "Show TV Apps side by side")
        XCTAssertFalse(bar.exists)
        done.tap()
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(bar.frame, frame)
    }

    func testLandscapeWatchPlaybackAndSearchResizeInPlace() throws {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = watchLandscapeOrientation
        let profile = UUID().uuidString
        launch(provider: "plex", additionalArguments: [
            "-demoLayoutProfile", profile, "-padMode", "eyesFree", "-demo.\(profile).remote.fullWidth.eyesFree", "NO"
        ])
        try requireResizableWatch()
        let toggle = app.buttons["watchToggleWidth"]
        let bar = app.buttons["eyesFreeBack"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let frame = bar.frame
        XCTAssertTrue(playingTitle(containing: "Northbound").waitForExistence(timeout: 8))
        capture("playing-side-by-side")
        toggle.tap()
        XCTAssertTrue(playingTitle(containing: "Northbound").waitForExistence(timeout: 5))
        XCTAssertFalse(bar.exists)
        capture("playing-full-width")
        let library = button(containing: "Demo Library")
        if !library.isHittable { app.swipeUp() }
        library.tap()
        let search = app.textFields["watchLibrarySearch"]
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 5))
        search.tap()
        let keyboard = app.keyboards.firstMatch
        typeNorth(on: keyboard)
        XCTAssertTrue(keyboard.exists)
        toggle.tap()
        XCTAssertEqual(search.value as? String, "North")
        XCTAssertTrue(keyboard.exists)
        let result = button(containing: "Northbound", inside: element("watchLibraryGrid"))
        XCTAssertTrue(result.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let player = element("watchMiniPlayer")
        if player.exists { XCTAssertLessThanOrEqual(result.frame.maxY, player.frame.minY + 1) }
        capture("search-side-by-side")
        toggle.tap()
        XCTAssertEqual(search.value as? String, "North")
        XCTAssertTrue(keyboard.exists)
        XCTAssertTrue(result.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture("search-full-width")
        app.buttons["watchReturnToRemote"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(bar.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(bar.frame, frame)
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

    func testJellyfinAcknowledgementKeepsSelectedPlexControls() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinAcceptedWithoutPlayback")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        let receipt = app.staticTexts["Play request sent"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        XCTAssertTrue(receipt.waitForNonExistence(timeout: 6))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        capture("plex-controls-after-jellyfin-receipt")
    }

    func testJellyfinPlaybackKeepsSelectedPlexControlsUntilUserSwitches() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        let receipt = app.staticTexts["Play request sent"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        XCTAssertTrue(receipt.waitForNonExistence(timeout: 6))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        XCTAssertFalse(playingTitle(containing: "Last Light").exists)

        element("watchOpenPlaybackControls").tap()
        element("watchPlaybackPlayerPicker").tap()
        app.buttons["watchControlProvider-jellyfin"].tap()
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 10))
        capture("jellyfin-controls-after-explicit-switch")
    }

    func testJellyfinUncertainDeliveryKeepsSelectedPlexControls() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinLostReceipt")
        try openJellyfinEpisodeListWithPlexControls()
        button(containing: "Last Light", inside: element("watchEpisodeList")).tap()
        let warning = app.staticTexts["Couldn't confirm delivery. Check the selected player before trying again."]
        XCTAssertTrue(warning.waitForExistence(timeout: 6))
        XCTAssertTrue(playingTitle(containing: "Northbound").exists)
        XCTAssertFalse(playingTitle(containing: "Last Light").exists)
    }

    func testJellyfinOpensAndWaitsForSlowTVBeforeSendingPlay() {
        openLibrary(provider: "jellyfin", scenario: "jellyfinSlowStartup", additionalArguments: [
            "-jellyfin.explicitTargets.v3", "{}"
        ])
        let grid = element("watchLibraryGrid")
        XCTAssertTrue(button(containing: "After the Rain", inside: grid).exists)
        button(containing: "Signal Fires", inside: grid).tap()
        let episodes = element("watchEpisodeList")
        XCTAssertTrue(episodes.waitForExistence(timeout: 5))
        XCTAssertTrue(episodes.buttons["Shuffle"].isHittable)
        XCTAssertTrue(episodes.buttons["Next episode"].isHittable)
        XCTAssertFalse(episodes.buttons["watchOpenJellyfinOnTV"].exists)
        button(containing: "Last Light", inside: episodes).tap()
        XCTAssertTrue(app.staticTexts["Opening Jellyfin on the TV…"].waitForExistence(timeout: 4))
        let receipt = app.staticTexts["Play request sent"]
        XCTAssertFalse(receipt.exists)
        capture("jellyfin-opening")
        XCTAssertTrue(receipt.waitForExistence(timeout: 15))
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 10))
    }

    func testJellyfinNextEpisodeOnlyFallsBackAfterSuccessfulEmptyLookup() {
        openLibrary(provider: "jellyfin", scenario: "jellyfinNextUpRetry", additionalArguments: [
            "-jellyfin.explicitTargets.v3", "{}"
        ])
        button(containing: "Signal Fires", inside: element("watchLibraryGrid")).tap()
        let next = element("watchEpisodeList").buttons["Next episode"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(app.staticTexts["Jellyfin returned an error (503)."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Play request sent"].exists)

        next.tap()
        XCTAssertTrue(app.staticTexts["Opening Jellyfin on the TV…"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Play request sent"].waitForExistence(timeout: 10))
        XCTAssertTrue(playingTitle(containing: "Low Tide").waitForExistence(timeout: 10))
    }

    func testCancellingJellyfinWhileLGStartsPreventsLatePlay() {
        openLibrary(provider: "jellyfin", scenario: "jellyfinSlowStartup", additionalArguments: [
            "-demoLGCursor", "YES", "-jellyfin.explicitTargets.v3", "{}"
        ])
        button(containing: "Signal Fires", inside: element("watchLibraryGrid")).tap()
        let next = element("watchEpisodeList").buttons["Next episode"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        let feedback = element("watchPlaybackFeedback")
        let cancel = feedback.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 4))
        cancel.tap()
        XCTAssertTrue(feedback.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["Play request sent"].waitForExistence(timeout: 12))
        XCTAssertFalse(playingTitle(containing: "Last Light").exists)
    }

    func testLatestEpisodeUsesTheSameJellyfinLaunch() {
        openLibrary(provider: "jellyfin", scenario: "jellyfinSlowStartup", additionalArguments: [
            "-jellyfin.explicitTargets.v3", "{}"
        ])
        button(containing: "Signal Fires", inside: element("watchLibraryGrid")).tap()
        let episodes = element("watchEpisodeList")
        XCTAssertTrue(episodes.waitForExistence(timeout: 5))
        button(containing: "Low Tide", inside: episodes).tap()
        XCTAssertTrue(element("watchPlaybackFeedback").buttons["Cancel"].waitForExistence(timeout: 4))
        button(containing: "Last Light", inside: episodes).tap()
        XCTAssertTrue(app.staticTexts["Play request sent"].waitForExistence(timeout: 15))
        XCTAssertTrue(playingTitle(containing: "Last Light").waitForExistence(timeout: 10))
    }

    func testJellyfinStartupTimeoutOffersManualOpenWithoutClaimingDelivery() {
        openLibrary(provider: "jellyfin", scenario: "jellyfinNoPlayer", additionalArguments: [
            "-jellyfin.explicitTargets.v3", "{}"
        ])
        button(containing: "Signal Fires", inside: element("watchLibraryGrid")).tap()
        let episodes = element("watchEpisodeList")
        XCTAssertTrue(episodes.waitForExistence(timeout: 5))
        episodes.buttons["Shuffle"].tap()
        XCTAssertTrue(app.staticTexts["Opening Jellyfin on the TV…"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["Play request sent"].waitForExistence(timeout: 45))
        XCTAssertTrue(app.buttons["Dismiss Jellyfin message"].waitForExistence(timeout: 5))
        XCTAssertTrue(episodes.buttons["watchOpenJellyfinOnTV"].isHittable)
    }

    func testRokuPlayRejectionKeepsTheSavedTargetUntilAnotherIsChosen() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinRejectedRokuPlayer", additionalArguments: [
            "-demoRokuPlayer", "YES", "-jellyfin.explicitTargets.v3", "{}"
        ])
        element("watchOpenPlaybackControls").tap()
        let picker = app.navigationBars["Now Playing"]
        element("watchPlaybackPlayerPicker").tap()
        let localPlayer = app.buttons["watchChoosePlayback-demo-jellyfin"]
        XCTAssertTrue(localPlayer.waitForExistence(timeout: 5))
        localPlayer.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        app.buttons["Done"].tap()
        let grid = element("watchLibraryGrid")
        button(containing: "Signal Fires", inside: grid).tap()
        let episodes = element("watchEpisodeList")
        let episode = button(containing: "Last Light", inside: episodes)
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        episode.tap()
        XCTAssertTrue(element("watchRokuPlaybackNotice").waitForExistence(timeout: 5))
        XCTAssertFalse(episode.exists)

        element("watchOpenPlaybackControls").tap()
        element("watchPlaybackPlayerPicker").tap()
        XCTAssertTrue(localPlayer.waitForExistence(timeout: 5))
        app.buttons["watchChoosePlayback-demo-jellyfin-alternate"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        episode.tap()
        XCTAssertTrue(app.staticTexts["Play request sent"].waitForExistence(timeout: 5))
    }

    func testOpenJellyfinRemainsAvailableWhenAnIdlePlayerRejectsPlay() throws {
        try requirePlacement("compact")
        openLibrary(provider: "jellyfin", scenario: "jellyfinIdleReceiverRejectsPlay")
        button(containing: "Signal Fires", inside: element("watchLibraryGrid")).tap()
        let episodes = element("watchEpisodeList")
        XCTAssertTrue(episodes.waitForExistence(timeout: 5))
        let open = episodes.buttons["watchOpenJellyfinOnTV"]
        XCTAssertTrue(open.isHittable)
        button(containing: "Last Light", inside: episodes).tap()
        XCTAssertTrue(app.buttons["Dismiss Jellyfin message"].waitForExistence(timeout: 5))
        XCTAssertTrue(open.isHittable)
        XCTAssertFalse(element("watchChooseAlternatePlayer").exists)
    }

    func testPlayerPickerSurvivesReceiverDisappearing() {
        launch(provider: "jellyfin", scenario: "jellyfinAlternateDisappearsWhileChoosing",
               additionalArguments: ["-padMode", "standard"])
        let compact = element("watchOpenPlaybackControls")
        let picker = element("watchPlaybackPlayerPicker")
        XCTAssertTrue(button(containing: "Demo Library").waitForExistence(timeout: 8))
        let usesMiniPlayer = compact.exists
        if usesMiniPlayer { compact.tap() }
        picker.tap()
        let bedroom = app.buttons["watchChoosePlayback-demo-jellyfin-bedroom"]
        XCTAssertTrue(bedroom.waitForExistence(timeout: 5))
        bedroom.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForNonExistence(timeout: 5))
        if usesMiniPlayer { app.buttons["Done"].tap() }
        let library = button(containing: "Demo Library")
        if !library.isHittable { app.swipeUp() }
        library.tap()
        if usesMiniPlayer { compact.tap() }
        picker.tap()
        XCTAssertTrue(bedroom.waitForExistence(timeout: 4))
        capture("players-before-disconnect")
        XCTAssertTrue(bedroom.waitForNonExistence(timeout: 12))
        let livingRoom = app.buttons["watchChoosePlayback-demo-jellyfin"]
        XCTAssertTrue(livingRoom.isHittable)
        capture("players-after-disconnect")
        livingRoom.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(playingTitle(containing: "Signal Fires").waitForExistence(timeout: 5))
        if usesMiniPlayer { app.buttons["Done"].tap() }
        XCTAssertTrue(element("watchLibraryGrid").isHittable)
    }

    func testUnavailableJellyfinTargetOffersAnotherListedPlayer() throws {
        try requirePlacement("compact")
        launch(provider: "jellyfin", scenario: "jellyfinAlternateDisappears")
        element("watchOpenPlaybackControls").tap()
        element("watchPlaybackPlayerPicker").tap()
        let bedroom = app.buttons["watchChoosePlayback-demo-jellyfin-bedroom"]
        XCTAssertTrue(bedroom.waitForExistence(timeout: 5))
        bedroom.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForNonExistence(timeout: 5))
        app.buttons["Done"].tap()

        let library = button(containing: "Demo Library")
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        if !library.isHittable { app.swipeUp() }
        library.tap()
        XCTAssertTrue(element("watchLibraryGrid").waitForExistence(timeout: 5))
        let message = app.staticTexts["The selected Jellyfin player is unavailable."]
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        capture("jellyfin-alternate-player-available")
        let menus = app.descendants(matching: .any).matching(identifier: "watchChooseAlternatePlayer")
        XCTAssertEqual(menus.count, 1)
        menus.element.tap()
        let player = app.buttons["Living Room TV"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        player.tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
    }

    func testBrowsingPlexDoesNotChangeDefaultJellyfinControlsAfterRelaunch() throws {
        try requirePlacement("compact")
        app.launchArguments = [
            "-demo", "-demoWatchLibrary", "YES", "-demoWatchScenario", "plexIdle",
            "-watch.controlProvider.v1", "", "-page", "1", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        app.launch()
        let browse = element("watchBrowseProvider")
        XCTAssertTrue(browse.waitForExistence(timeout: 5))
        let plexTab = browse.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Plex")).firstMatch
        XCTAssertTrue(plexTab.waitForExistence(timeout: 5))
        plexTab.tap()
        let jellyfinPlayback = playingTitle(containing: "Signal Fires")
        XCTAssertTrue(jellyfinPlayback.waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(plexTab.waitForExistence(timeout: 5))
        XCTAssertTrue(plexTab.isSelected)
        XCTAssertTrue(jellyfinPlayback.waitForExistence(timeout: 8))
        capture("jellyfin-controls-while-browsing-plex-after-relaunch")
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
        app.buttons["watchReturnToRemote"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        app.buttons["remoteToolsMenu"].tap()
        app.collectionViews.buttons["Watch"].tap()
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
        choosePlayer("demo-jellyfin", label: "Jellyfin · Living Room TV")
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
        app.buttons["watchReturnToRemote"].tap()
        XCTAssertTrue(app.buttons["Dismiss Plex message"].isHittable)
        XCTAssertTrue(app.staticTexts["watchPlaybackFeedbackTarget"].label.contains("Living Room TV"))
        app.buttons["remoteToolsMenu"].tap()
        app.collectionViews.buttons["Watch"].tap()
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
        app.buttons["watchReturnToRemote"].tap()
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
        app.buttons["watchReturnToRemote"].tap()
        let switchedToRemote = NSPredicate(format: "hittable == false")
        let transition = XCTNSPredicateExpectation(predicate: switchedToRemote, object: pause)
        XCTAssertEqual(XCTWaiter.wait(for: [transition], timeout: 5), .completed)
        app.buttons["remoteToolsMenu"].tap()
        app.collectionViews.buttons["Watch"].tap()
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

    func testSelectedSeasonSurvivesRotationBetweenWatchAndCompanion() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer {
            let restore = original.isValidInterfaceOrientation ? original : .portrait
            if device.orientation != restore { device.orientation = restore }
        }
        device.orientation = .portrait
        openLibrary(provider: "plex", scenario: "multipleSeasons", additionalArguments: ["-padMode", "standard"])
        button(containing: "Northbound", inside: element("watchLibraryGrid")).tap()
        let episodes = element("watchEpisodeList")
        let first = button(containing: "Low Tide", inside: episodes)
        let second = button(containing: "Onward", inside: episodes)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        button(containing: "Season", inside: episodes).tap()
        app.buttons["Season 2"].firstMatch.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        for orientation: UIDeviceOrientation in [.landscapeLeft, .portrait] {
            device.orientation = orientation
            XCTAssertTrue(second.waitForExistence(timeout: 5))
            XCTAssertFalse(first.exists)
            capture(orientation.isLandscape ? "season-landscape" : "season-portrait")
        }
    }

    private func typeNorth(on keyboard: XCUIElement) {
        XCTAssertTrue(keyboard.wait(for: \.isHittable, toEqual: true, timeout: 5))
        // Tap the software keys so the keyboard and its suggestion bar stay on screen.
        for key in ["n", "o", "r", "t", "h"] {
            keyboard.keys.matching(NSPredicate(format: "label ==[c] %@", key)).firstMatch.tap()
        }
    }

    func testLandscapeWatchSearchSurvivesKeyboardAndRotation() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        openLibrary(provider: "plex", additionalArguments: ["-padMode", "standard"])
        let search = app.textFields["watchLibrarySearch"]
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 5))
        search.tap()
        let keyboard = app.keyboards.firstMatch
        typeNorth(on: keyboard)
        XCTAssertEqual(search.value as? String, "North")
        let result = button(containing: "Northbound", inside: element("watchLibraryGrid"))
        XCTAssertTrue(result.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(keyboard.exists)
        XCTAssertLessThanOrEqual(result.frame.maxY, keyboard.frame.minY + 1)
        capture("landscape-search")
        device.orientation = .portrait
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(search.value as? String, "North")
        search.typeText("bound")
        XCTAssertEqual(search.value as? String, "Northbound")
        let grid = element("watchLibraryGrid")
        XCTAssertTrue(button(containing: "Northbound", inside: grid).waitForExistence(timeout: 5))
        XCTAssertTrue(button(containing: "After the Rain", inside: grid).waitForNonExistence(timeout: 5))
        capture("rotated-search")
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
        openLibrary(provider: "jellyfin", additionalArguments: ["-demo.default.remote.fullWidth.watch", "YES"])
        XCTAssertFalse(app.buttons["watchToggleWidth"].exists)
        let playback = element("watchNowPlayingPanel")
        let search = app.textFields["watchLibrarySearch"]
        XCTAssertTrue(playback.waitForExistence(timeout: 5))

        device.orientation = .landscapeLeft
        let miniPlayer = element("watchOpenPlaybackControls")
        XCTAssertTrue(miniPlayer.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["watchToggleWidth"].exists)
        XCTAssertEqual(app.buttons["watchReturnToRemote"].label, "Close Watch")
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
        let ok = app.buttons["OK"]
        XCTAssertTrue(ok.isHittable)
        XCTAssertGreaterThan(ok.frame.minY, window.midY)
        XCTAssertGreaterThan(ok.frame.minY, miniPlayer.frame.maxY)
        XCTAssertTrue(miniPlayer.isHittable)

        device.orientation = .portrait
        XCTAssertTrue(playback.waitForExistence(timeout: 5))
        XCTAssertTrue(search.isHittable)
        XCTAssertEqual(app.buttons["watchReturnToRemote"].label, "Close Watch")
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
            "-demo", "-demoWatchLibrary", "YES", "-watch.browseProvider", provider, "-watch.controlProvider.v1", provider,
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
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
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
