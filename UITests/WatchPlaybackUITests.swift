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
            if placement == "split" {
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

            let playing = app.descendants(matching: .any)
                .matching(NSPredicate(format: "(identifier == %@ OR identifier == %@) AND (label CONTAINS %@)",
                                      "watchPlayingTitle", "watchOpenPlaybackControls", "Last Light"))
                .firstMatch
            XCTAssertTrue(playing.waitForExistence(timeout: 10))
            capture("\(provider)-episodes")
            app.buttons["watchLibraryBack"].tap()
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

    private func openLibrary(provider: String) {
        app.launchArguments = [
            "-demo", "-demoWatchLibrary", "YES", "-watch.browseProvider", provider,
            "-page", "1", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        app.launch()
        let library = button(containing: "Demo Library")
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        if !library.isHittable { app.swipeUp() }
        library.tap()
        XCTAssertTrue(button(containing: "After the Rain").waitForExistence(timeout: 5))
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
