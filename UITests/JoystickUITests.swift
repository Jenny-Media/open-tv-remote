import XCTest
import UIKit

final class JoystickUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
    }

    private func launch(openMode: Bool = true, logInput: Bool = true, sideBySide: Bool = false,
                        watch: Bool = false, additionalArguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-jellyfin.enabled", "NO", "-page", watch ? "1" : "0",
                               "-demoInputLog", logInput ? "YES" : "NO", "-demoEyesFree", openMode ? "YES" : "NO"]
        if sideBySide {
            // Exercise the companion pane without changing the user's saved layout.
            for mode in ["standard", "eyesFree", "cursor"] {
                app.launchArguments += ["-demo.default.remote.fullWidth.\(mode)", "NO"]
            }
        }
        app.launchArguments += additionalArguments
        app.launch()
        if openMode { XCTAssertTrue(stick.waitForExistence(timeout: 10)) }
    }

    private var log: XCUIElement { app.staticTexts["eyesFreeInputLog"] }
    private var keyboardLog: XCUIElement { app.staticTexts["demoPadInputLog"] }
    private var stick: XCUIElement { app.descendants(matching: .any).matching(identifier: "eyesFreeStick").firstMatch }
    private var count: Int { Int(log.label.split(separator: ":").first ?? "-1") ?? -1 }

    private var navigationBack: XCUIElement { app.buttons["remoteNavigationBack"] }
    private var toolsMenu: XCUIElement { app.buttons["remoteToolsMenu"] }
    private var tvAppsSheet: XCUIElement { app.otherElements["tvAppsSheet"] }
    // The same actions can also be visible behind the menu on a wide remote.
    private var menuItems: XCUIElementQuery { app.collectionViews.buttons }
    private var styleButtons: [XCUIElement] {
        ["standard", "eyesFree", "cursor"].map { app.buttons["remoteMode-" + $0] }
    }
    private var modeControls: [XCUIElement] {
        let picker = app.buttons["remoteModePicker"]
        return picker.exists ? [picker] : styleButtons
    }
    private var shortcuts: [XCUIElement] {
        ["watch", "keyboard", "apps", "numbers"].map { app.buttons["remoteShortcut-" + $0] }
    }

    private func assertWatchShortcut(file: StaticString = #filePath, line: UInt = #line) {
        let watchButtons = app.buttons.matching(NSPredicate(format: "label == %@", "Watch"))
        XCTAssertEqual(watchButtons.count, shortcuts[0].exists ? 1 : 0, file: file, line: line)
        if shortcuts[0].exists { XCTAssertTrue(shortcuts[0].isSelected, file: file, line: line) }
    }

    private func openTool(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(toolsMenu.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        toolsMenu.tap()
        let item = menuItems[name]
        XCTAssertTrue(item.waitForExistence(timeout: 5), name, file: file, line: line)
        item.tap()
    }

    private func assertToolHeader(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let close = app.buttons["closeRemoteTool"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        XCTAssertEqual(close.label, title, file: file, line: line)
        XCTAssertEqual(app.buttons.matching(identifier: "closeRemoteTool").count, 1, file: file, line: line)
        XCTAssertGreaterThanOrEqual(close.frame.width, 43.9, file: file, line: line)
        XCTAssertGreaterThanOrEqual(close.frame.height, 43.9, file: file, line: line)
        for id in ["remoteKeyboardShortcut", "remoteMode-keypad", "remoteAppsShortcut", "appsKeyboardShortcut", "appsNumberShortcut"] {
            XCTAssertFalse(app.buttons[id].exists, id, file: file, line: line)
        }
    }

    private func assertRemoteMenu(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(toolsMenu.isHittable, file: file, line: line)
        XCTAssertGreaterThanOrEqual(toolsMenu.frame.height, 43.9, file: file, line: line)
        for id in ["remoteKeyboardShortcut", "remoteMode-keypad", "watchReturnToRemote"] {
            XCTAssertFalse(app.buttons[id].exists, id, file: file, line: line)
        }
    }

    private func checkTVControlsInMore(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(app.buttons["TV Controls"].exists, file: file, line: line)
        openTool("TV Controls", file: file, line: line)
        let close = app.buttons["Close TV Controls"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        XCTAssertTrue(app.buttons["Mute"].exists, file: file, line: line)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), file: file, line: line)
    }

    private func assertGestureBack(_ id: String, below surface: XCUIElement,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let back = app.buttons[id]
        XCTAssertTrue(back.isHittable, file: file, line: line)
        XCTAssertGreaterThanOrEqual(back.frame.height, 43.9, file: file, line: line)
        var area = surface.frame
        if id == "lgCursorBack" {
            let strip = app.descendants(matching: .any).matching(identifier: "Scroll strip").firstMatch
            XCTAssertTrue(strip.isHittable, file: file, line: line)
            area = area.union(strip.frame)
        }
        XCTAssertEqual(back.frame.minX, area.minX, accuracy: 2, file: file, line: line)
        XCTAssertEqual(back.frame.maxX, area.maxX, accuracy: 2, file: file, line: line)
        XCTAssertGreaterThanOrEqual(back.frame.minY - area.maxY, 5, file: file, line: line)
        XCTAssertLessThan(app.windows.firstMatch.frame.maxY - back.frame.maxY, 85, file: file, line: line)
    }

    func testKeyboardModesPortrait() {
        checkKeyboardModes(orientation: .portrait)
    }

    func testKeyboardModesLandscape() {
        checkKeyboardModes(orientation: .landscapeLeft)
    }

    private func checkKeyboardModes(orientation: UIDeviceOrientation) {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = orientation
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "standard", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ])
        let keyboard = app.keyboards.firstMatch
        let live = app.buttons["keyboardInput-live"]
        let compose = app.buttons["keyboardInput-compose"]
        let field = app.textFields["Search or type…"]
        let send = app.buttons["Send text"]
        let done = app.buttons["closeRemoteTool"]
        func checkVisibleControls() {
            if app.buttons["tabletopTVSelection"].exists {
                let navigation = app.buttons["Home"].frame
                XCTAssertGreaterThan(app.buttons["Menu"].frame.minY, navigation.maxY)
                XCTAssertGreaterThan(app.buttons["Up"].frame.minY, navigation.maxY)
                XCTAssertLessThan(app.buttons["Mute"].frame.maxY, compose.frame.minY)
            } else if app.buttons["Play or pause"].exists && orientation.isLandscape {
                let play = app.buttons["Play or pause"]
                XCTAssertTrue(play.isHittable)
                XCTAssertGreaterThanOrEqual(play.frame.minY, done.frame.maxY)
            }
        }
        openTool("Keyboard")
        XCTAssertTrue(keyboard.wait(for: \.isHittable, toEqual: true, timeout: 6))
        Thread.sleep(forTimeInterval: 0.5)
        captureKeyboard("input-live")
        checkVisibleControls()
        XCTAssertTrue(live.isSelected)
        XCTAssertTrue(compose.isHittable)
        XCTAssertTrue(done.isHittable)
        XCTAssertFalse(field.exists)
        compose.tap()
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(keyboard.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(compose.isSelected)
        XCTAssertFalse(send.isEnabled)
        // Exercise the visible software keyboard. Injecting hardware keystrokes can dismiss it.
        for key in ["d", "u", "n", "e"] { tapSystemKey(key, on: keyboard) }
        XCTAssertEqual((field.value as? String)?.lowercased(), "dune")
        Thread.sleep(forTimeInterval: 0.5)
        captureKeyboard("input-compose")
        checkVisibleControls()
        XCTAssertTrue(send.isHittable)
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertLessThan(keyboard.frame.minY, app.frame.maxY)
        XCTAssertTrue(done.isHittable)
        live.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(keyboard.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(live.isSelected)
        done.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
    }

    func testKeyboardSeparatesDraftAndLiveInputAcrossModeChanges() {
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard"])
        let field = app.textFields["Search or type…"]
        let keyboard = app.keyboards.firstMatch
        let compose = app.buttons["keyboardInput-compose"]
        let live = app.buttons["keyboardInput-live"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        tapSystemKey("x", on: keyboard)
        XCTAssertEqual(keyboardLog.label, "1:x")
        compose.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Send text"].isEnabled)
        field.typeText("Nature documentaries")
        XCTAssertEqual(keyboardLog.label, "1:x")
        live.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        tapSystemKey("z", on: keyboard)
        XCTAssertEqual(keyboardLog.label, "2:z")
        compose.tap()
        XCTAssertEqual(field.value as? String, "Nature documentaries")
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        openTool("Keyboard")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Nature documentaries")
        XCTAssertEqual(keyboardLog.label, "2:z")
        app.buttons["Send text"].tap()
        XCTAssertEqual(keyboardLog.label, "3:Nature documentaries")
        XCTAssertFalse(app.buttons["Send text"].isEnabled)
    }

    func testKeyboardChoiceRelaunchesPerTVWithoutPersistingDraft() {
        let profile = UUID().uuidString
        func openTV(lg: Bool, buffered: Bool = false) {
            launch(openMode: false, additionalArguments: [
                "-padMode", "keyboard", "-demoKeyboardProfile", profile, "-demoLGCursor", lg ? "YES" : "NO",
                "-demoBufferedKeyboard", buffered ? "YES" : "NO"
            ])
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
        }
        openTV(lg: true)
        app.buttons["keyboardInput-compose"].tap()
        app.textFields["Search or type…"].typeText("Private draft")
        app.terminate()
        openTV(lg: false)
        XCTAssertTrue(app.buttons["keyboardInput-live"].isSelected)
        app.terminate()
        openTV(lg: true)
        XCTAssertTrue(app.buttons["keyboardInput-compose"].isSelected)
        XCTAssertFalse(app.buttons["Send text"].isEnabled)
        app.buttons["keyboardInput-live"].tap()
        app.terminate()
        openTV(lg: true)
        XCTAssertTrue(app.buttons["keyboardInput-live"].isSelected)
        app.terminate()
        openTV(lg: false, buffered: true)
        XCTAssertTrue(app.textFields["Search or type…"].isHittable)
        XCTAssertFalse(app.buttons["keyboardInput-live"].exists)
    }

    func testFullWidthLandscape() throws {
        let folded = ProcessInfo.processInfo.environment["OPEN_REMOTE_DUO_POSTURE"] == "closed"
        if UIDevice.current.userInterfaceIdiom == .phone && !folded { try requireStandardIPhone() }
        checkFullWidth(orientation: .landscapeLeft, verticalToolbar: folded)
    }

    func testFullWidthOpenDuo() throws {
        try requireDuoPosture("flat-landscape")
        checkFullWidth(orientation: .portrait, verticalToolbar: true)
    }

    private func assertEvenBarSpacing(_ frames: [CGRect], file: StaticString = #filePath, line: UInt = #line) {
        // Compare actual touch targets, allowing for rounding at the display's pixel boundaries.
        guard let first = frames.first, let last = frames.last, frames.count > 1 else {
            return XCTFail("Expected at least two buttons in the capsule", file: file, line: line)
        }
        let step = (last.midX - first.midX) / CGFloat(frames.count - 1)
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.midX, first.midX + CGFloat(index) * step, accuracy: 0.5, file: file, line: line)
            XCTAssertEqual(frame.width, abs(step), accuracy: 0.5, file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.width, 43.9, file: file, line: line)
        }
    }

    /// Check the rendered row, including windows narrower than the device's landscape display.
    private func checkAdaptiveShortcuts(file: StaticString = #filePath, line: UInt = #line) -> [XCUIElement] {
        XCTAssertEqual(toolsMenu.label, "More", file: file, line: line)
        let buttons = shortcuts
        let visible = buttons.filter(\.exists)
        XCTAssertEqual(visible.map(\.identifier), buttons.prefix(visible.count).map(\.identifier), file: file, line: line)
        for button in visible {
            XCTAssertTrue(button.isHittable, file: file, line: line)
        }
        let back = navigationBack.frame
        let width = back.union(app.buttons["Home"].frame).width
        // The 48-point Back button scales with the bar. Allow for pixel rounding at a breakpoint.
        let scale = max(1, back.width / 48)
        let minimum = RemoteShortcutLayout(width: width, scale: scale + 0.5 / 48).shortcuts.count
        let maximum = RemoteShortcutLayout(width: width, scale: max(1, scale - 0.5 / 48)).shortcuts.count
        XCTAssertTrue((minimum...maximum).contains(visible.count),
                      "Expected \(minimum)...\(maximum) shortcuts across \(width) points, got \(visible.count)",
                      file: file, line: line)
        if !app.buttons["remoteModePicker"].exists {
            assertEvenBarSpacing((styleButtons + visible + [toolsMenu]).map(\.frame), file: file, line: line)
        }
        return visible
    }

    func testIPadModeTargetsStayFixedWhileToolsAreOpen() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, sideBySide: true, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "standard", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue
        ])
        XCTAssertTrue(toolsMenu.waitForExistence(timeout: 5))
        let portrait = app.windows.firstMatch.frame
        try XCTSkipUnless(portrait.height > portrait.width, "Requires a portrait window before rotation.")
        let promoted = checkAdaptiveShortcuts()
        let originalFrames = promoted.map(\.frame)
        let fixedButtons = modeControls + [toolsMenu]
        let positions = fixedButtons.map(\.frame)
        openTool("Number pad")
        let done = app.buttons["closeRemoteTool"]
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(promoted.map(\.frame), originalFrames)
        for button in promoted { XCTAssertEqual(button.isSelected, button.identifier == "remoteShortcut-numbers") }
        XCTAssertEqual(fixedButtons.map(\.frame), positions)
        if shortcuts[3].exists { shortcuts[3].tap() }
        else { done.tap() }
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 5))
        XCTAssertEqual(promoted.map(\.frame), originalFrames)
        XCTAssertEqual(fixedButtons.map(\.frame), positions)

        device.orientation = .landscapeLeft
        let landscape = app.windows.firstMatch.frame
        try XCTSkipUnless(RemoteWindowLayout(size: landscape.size, division: nil).fitsSideBySideRemote,
                          "Requires a window that can show the companion panel after rotation.")
        XCTAssertTrue(app.buttons["ipadSwapSides"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        selectMode("cursor", title: "Cursor")
        XCTAssertTrue(app.buttons["lgCursorBack"].waitForExistence(timeout: 5))
        // A narrow split pane can replace the three portrait buttons with a single picker.
        let splitButtons = modeControls + [toolsMenu]
        let splitPositions = splitButtons.map(\.frame)
        let splitShortcuts = checkAdaptiveShortcuts()
        let watch = splitShortcuts.first
        let watchFrame = watch?.frame
        openTool("Watch")
        XCTAssertTrue(app.buttons["watchReturnToRemote"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        // The six demo favorites should never leave a single tile on the last row.
        let favorites = ["Netflix", "YouTube", "Prime Video", "Disney+", "Apple TV", "Jellyfin"]
        let rows = Dictionary(grouping: favorites) { app.buttons["Open " + $0].frame.minY.rounded() }
        XCTAssertEqual(Set(rows.values.map(\.count)).count, 1)
        if let watch {
            XCTAssertTrue(watch.isSelected)
            XCTAssertEqual(watch.frame, watchFrame)
        }
        XCTAssertEqual(splitButtons.map(\.frame), splitPositions)
        app.buttons["All apps"].tap()
        XCTAssertTrue(app.buttons["Open YouTube"].waitForExistence(timeout: 5))
        if let watch { XCTAssertFalse(watch.isSelected) }
        (shortcuts[2].exists ? shortcuts[2] : done).tap()
        XCTAssertTrue(app.buttons["All apps"].waitForExistence(timeout: 5))
        if let watch { XCTAssertTrue(watch.isSelected) }
        (watch ?? app.buttons["watchReturnToRemote"]).tap()
        XCTAssertTrue(app.buttons["ipadSwapSides"].waitForExistence(timeout: 5))
        if let watch { XCTAssertEqual(watch.frame, watchFrame) }
        XCTAssertEqual(splitButtons.map(\.frame), splitPositions)
    }

    func testIPadKeyboardShortcutSwitchesAndClosesInPlace() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "standard", "-demoBufferedKeyboard", "YES"
        ])
        XCTAssertTrue(toolsMenu.waitForExistence(timeout: 5))
        let promoted = checkAdaptiveShortcuts()
        try XCTSkipUnless(promoted.count >= 2, "Requires a window wide enough for the Keyboard shortcut.")
        let frames = promoted.map(\.frame)
        let keyboard = promoted[1]
        openTool("Number pad")
        XCTAssertTrue(app.buttons["0"].waitForExistence(timeout: 5))
        keyboard.tap()
        let draft = app.textFields["Search or type…"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.typeText("Nature")
        XCTAssertTrue(keyboard.isSelected)
        XCTAssertEqual(promoted.map(\.frame), frames)
        captureKeyboard("keyboard-active")
        keyboard.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["closeRemoteTool"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(keyboard.isSelected)
        keyboard.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.value as? String, "Nature")
        XCTAssertEqual(promoted.map(\.frame), frames)
    }

    func testAdaptiveBarLandscape() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        let posture = ProcessInfo.processInfo.environment["OPEN_REMOTE_DUO_POSTURE"]
        // The unfolded inner display is landscape when the device is upright.
        device.orientation = posture == "book" || posture?.hasPrefix("flat-") == true ? .portrait : .landscapeLeft
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "standard", "-demoLayoutProfile", UUID().uuidString,
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue
        ])
        XCTAssertTrue(toolsMenu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let tabletop = app.buttons["tabletopTVSelection"].exists
        let book = app.buttons["bookSwapSides"].exists
        if posture == "tabletop" { XCTAssertTrue(tabletop) }
        if posture == "book" { XCTAssertTrue(book) }
        let visible = checkAdaptiveShortcuts()
        let positions = visible.map(\.frame)
        let modePositions = tabletop ? styleButtons.map(\.frame) : []
        let done = app.buttons["closeRemoteTool"]
        for (index, button) in visible.enumerated() {
            XCTAssertTrue(button.isHittable)
            button.tap()
            if index == 0 {
                let remote = app.buttons["watchReturnToRemote"]
                XCTAssertTrue(remote.wait(for: \.isHittable, toEqual: true, timeout: 5))
                if button.exists { XCTAssertTrue(button.isSelected) }
                XCTAssertFalse(app.buttons["remoteHideSidePanel"].exists)
                if tabletop { XCTAssertEqual(styleButtons.map(\.frame), modePositions) }
                if button.exists { button.tap() }
                else { remote.tap() }
                XCTAssertTrue(remote.waitForNonExistence(timeout: 5))
            } else {
                if index == 1 {
                    XCTAssertTrue(app.keyboards.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5))
                }
                assertToolHeader(["", "Close Keyboard", "Close TV Apps", "Close number pad"][index])
                XCTAssertFalse(app.buttons["remoteHideSidePanel"].exists)
                if button.exists {
                    XCTAssertTrue(button.isSelected)
                    button.tap()
                } else { done.tap() }
                XCTAssertTrue(done.waitForNonExistence(timeout: 5))
            }
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertFalse(button.isSelected)
            XCTAssertEqual(positions, visible.map(\.frame))
        }

        let window = app.windows.firstMatch.frame
        let fitsPanel = RemoteWindowLayout(size: window.size, division: nil).fitsSideBySideRemote
        if tabletop || book || !fitsPanel {
            toolsMenu.tap()
            assertAdaptiveMenu()
            XCTAssertFalse(menuItems["Show Side Panel"].exists)
            XCTAssertFalse(menuItems["Hide Side Panel"].exists)
            return
        }
        openTool("Show Side Panel")
        let hide = app.buttons["remoteHideSidePanel"]
        let swap = app.buttons["ipadSwapSides"]
        if window.height >= 480 || hide.exists {
            XCTAssertTrue(hide.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(swap.isHittable)
            let firstSide = hide.frame.midX < window.midX
            captureKeyboard("adaptive-panel")
            swap.tap()
            XCTAssertTrue(hide.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertNotEqual(hide.frame.midX < window.midX, firstSide)
            captureKeyboard("adaptive-swapped")
            hide.tap()
            XCTAssertTrue(hide.waitForNonExistence(timeout: 5))
            XCTAssertEqual(visible.map(\.frame), positions)
            openTool("Show Side Panel")
            XCTAssertEqual(hide.frame.midX < window.midX, !firstSide)
            swap.tap()
        }
        openTool("Hide Side Panel")
        XCTAssertTrue(toolsMenu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(visible.map(\.frame), positions)
    }

    private func assertAdaptiveMenu() {
        XCTAssertTrue(menuItems["Watch"].waitForExistence(timeout: 5))
        for title in ["Keyboard", "TV Apps", "Number pad"] {
            XCTAssertTrue(menuItems[title].exists, title)
        }
    }

    func testAdaptiveBarUsesMenuAtAccessibilitySize() {
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "standard", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue
        ])
        XCTAssertTrue(toolsMenu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["remoteModePicker"].isHittable)
        XCTAssertEqual(toolsMenu.label, "More")
        XCTAssertTrue(shortcuts.filter(\.exists).isEmpty)
        toolsMenu.tap()
        assertAdaptiveMenu()
        XCTAssertFalse(menuItems["Show Side Panel"].exists)
        XCTAssertFalse(menuItems["Hide Side Panel"].exists)
    }

    private func checkFullWidth(orientation: UIDeviceOrientation, verticalToolbar: Bool) {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = orientation
        let arguments = ["-demoLGCursor", "YES", "-padMode", "standard", "-demoLayoutProfile", UUID().uuidString,
                         "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launch(openMode: false, logInput: false, additionalArguments: arguments)

        func assertLayout(full: Bool, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(navigationBack.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
            let home = app.buttons["Home"]
            XCTAssertTrue(home.isHittable, file: file, line: line)
            let row = navigationBack.frame.union(home.frame)
            let width = app.windows.firstMatch.frame.width
            XCTAssertEqual(row.width > width * 0.65, full, file: file, line: line)
            if verticalToolbar {
                assertDuoVolume(file: file, line: line)
            } else {
                XCTAssertEqual(app.buttons["Volume up"].exists, !full, file: file, line: line)
            }
            if full {
                // Duo reserves one edge for its system toolbar.
                XCTAssertLessThan(row.minX, width * 0.2, file: file, line: line)
                XCTAssertGreaterThan(row.maxX, width * 0.8, file: file, line: line)
                XCTAssertFalse(app.buttons["ipadSwapSides"].exists, file: file, line: line)
            }
        }

        assertLayout(full: true)
        let ok = app.buttons["OK"].frame
        XCTAssertEqual(ok.midX, navigationBack.frame.union(app.buttons["Home"].frame).midX, accuracy: 2)
        XCTAssertEqual(ok.width, ok.height, accuracy: 2)
        captureKeyboard("wide-dpad")
        openTool("Show Side Panel")
        assertLayout(full: false)

        selectMode("eyesFree", title: "Joystick")
        assertLayout(full: true)
        assertGestureBack("eyesFreeBack", below: stick)
        captureKeyboard("wide-joystick")

        selectMode("cursor", title: "Cursor")
        assertLayout(full: true)
        let cursor = app.buttons["lgCursorTouchpad"]
        assertGestureBack("lgCursorBack", below: cursor)
        captureKeyboard("wide-cursor")

        toolsMenu.tap()
        XCTAssertTrue(app.buttons["TV Controls"].wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(menuItems["Show Side Panel"].isHittable)
        captureKeyboard("wide-menu")
        app.buttons["TV Controls"].tap()
        XCTAssertTrue(app.popovers.buttons["Volume up"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        captureKeyboard("wide-controls")
        XCTAssertTrue(app.buttons["Mute"].isHittable)
        app.buttons["Close TV Controls"].tap()
        assertLayout(full: true)

        openTool("Number pad")
        let done = app.buttons["closeRemoteTool"]
        XCTAssertTrue(done.waitForExistence(timeout: 4))
        XCTAssertLessThan(app.buttons["lgCursorBack"].frame.width, app.windows.firstMatch.frame.width / 2)
        done.tap()
        assertLayout(full: true)
        openTool("Show Side Panel")
        assertLayout(full: false)

        // D-pad and Cursor opted into Side by Side. Joystick still uses the default.
        app.terminate()
        launch(openMode: false, logInput: false, additionalArguments: arguments)
        assertLayout(full: false)
        openTool("Hide Side Panel")
        assertLayout(full: true)
        selectMode("eyesFree", title: "Joystick")
        assertLayout(full: true)
        openTool("Show Side Panel")
        assertLayout(full: false)
        selectMode("cursor", title: "Cursor")
        assertLayout(full: false)
    }

    func testFullWidthPhoneTools() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(logInput: false, additionalArguments: ["-demoLGCursor", "YES", "-demoLayoutProfile", UUID().uuidString,
                                                      "-AppleLanguages", "(en)", "-AppleLocale", "en_US"])
        let bar = app.buttons["eyesFreeBack"]
        let width = bar.frame.width
        XCTAssertGreaterThan(width, app.windows.firstMatch.frame.width * 0.65)
        func assertRestored(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(bar.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
            XCTAssertEqual(bar.frame.width, width, accuracy: 1, file: file, line: line)
            XCTAssertFalse(app.buttons["Volume up"].exists, file: file, line: line)
        }
        openTool("TV Controls")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.navigationBars["Settings"].buttons["Done"].tap()
        assertRestored()
        openTool("TV Controls")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Living Room LG")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["TVs"].waitForExistence(timeout: 5))
        app.navigationBars["TVs"].buttons["Done"].tap()
        assertRestored()

        for browser in ["Watch", "TV Apps"] {
            openTool(browser)
            openTool("TV Controls")
            XCTAssertTrue(app.buttons["Mute"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            captureKeyboard("browsing-controls-" + browser)
            app.buttons["Close TV Controls"].tap()
            let close = app.buttons[browser == "Watch" ? "watchReturnToRemote" : "closeRemoteTool"]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
            close.tap()
            assertRestored()
        }
        openTool("Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.buttons["closeRemoteTool"].tap()
        assertRestored()

        device.orientation = .portrait
        // Only the active page should expose its header after rotating back to portrait.
        XCTAssertTrue(app.buttons["Settings"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Settings")).count, 1)
        XCTAssertFalse(app.staticTexts["Watch"].exists)
        toolsMenu.tap()
        XCTAssertTrue(menuItems["Watch"].waitForExistence(timeout: 5))
        XCTAssertFalse(menuItems["Show Side Panel"].exists)
        XCTAssertFalse(menuItems["Hide Side Panel"].exists)
        menuItems["Watch"].tap()
        app.buttons["watchReturnToRemote"].tap()
        device.orientation = .landscapeRight
        assertRestored()
    }

    func testNavigationRowPortrait() {
        checkQuickTools(orientation: .portrait, navigationOnly: true)
    }

    func testNavigationRowLandscape() {
        checkQuickTools(orientation: .landscapeLeft, navigationOnly: true)
    }

    func testQuickToolsPortrait() {
        checkQuickTools(orientation: .portrait)
    }

    func testQuickToolsLandscape() {
        checkQuickTools(orientation: .landscapeLeft)
    }

    private func checkQuickTools(orientation: UIDeviceOrientation, navigationOnly: Bool = false) {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = orientation
        launch(openMode: false, logInput: false, sideBySide: true, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "standard", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ])

        func capture(_ name: String, showing element: XCUIElement) {
            let ready = element.wait(for: \.isHittable, toEqual: true, timeout: 6)
            // The system keyboard becomes hittable before its presentation finishes.
            if name == "keyboard" { Thread.sleep(forTimeInterval: 0.45) }
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "quick-" + name
            image.lifetime = .keepAlways
            add(image)
            XCTAssertTrue(ready, name)
        }

        XCTAssertTrue(toolsMenu.waitForExistence(timeout: 5))
        let styles = modeControls
        let visible = shortcuts.filter(\.exists)
        if orientation == .portrait && UIDevice.current.userInterfaceIdiom == .phone
            && app.windows.firstMatch.frame.width < 490 {
            XCTAssertTrue(visible.isEmpty)
        }
        let controls = [navigationBack] + styles + visible + [toolsMenu, app.buttons["Home"]]
        var positions: [CGRect] = []
        func checkRow(selected: Int, file: StaticString = #filePath, line: UInt = #line) {
            assertRemoteMenu(file: file, line: line)
            let frames = controls.map { $0.frame }
            if styles.count > 1 {
                assertEvenBarSpacing(Array(frames.dropFirst().dropLast()), file: file, line: line)
            }
            if positions.isEmpty { positions = frames }
            for (index, frame) in frames.enumerated() {
                let control = controls[index]
                XCTAssertTrue(control.isHittable, file: file, line: line)
                XCTAssertGreaterThanOrEqual(frame.width, 43.9, file: file, line: line)
                XCTAssertGreaterThanOrEqual(frame.height, 43.9, file: file, line: line)
                XCTAssertEqual(frame.midY, frames[0].midY, accuracy: 1, file: file, line: line)
                if index > 0 {
                    XCTAssertGreaterThanOrEqual(frame.minX, frames[index - 1].maxX - 0.5, file: file, line: line)
                }
                XCTAssertEqual(frame, positions[index], file: file, line: line)
            }
            if styles.count == 1 {
                let title = ["D-pad", "Joystick", "Cursor"][selected]
                XCTAssertEqual(styles[0].label, "Control mode, \(title)", file: file, line: line)
            } else {
                XCTAssertTrue(styles[selected].isSelected, file: file, line: line)
            }
        }

        capture("dpad", showing: app.buttons["OK"])
        checkRow(selected: 0)
        selectMode("eyesFree", title: "Joystick")
        capture("joystick", showing: stick)
        checkRow(selected: 1)
        assertGestureBack("eyesFreeBack", below: stick)
        selectMode("cursor", title: "Cursor")
        let cursor = app.buttons["lgCursorTouchpad"]
        capture("cursor", showing: cursor)
        checkRow(selected: 2)
        assertGestureBack("lgCursorBack", below: cursor)
        let backPosition = app.buttons["lgCursorBack"].frame
        let selection = app.buttons["remoteMode-cursor"]
        let home = app.buttons["Home"]
        let tabletop = app.buttons["tabletopTVSelection"].exists
        let panel = cursor.frame
        // The system toolbar can push one edge of a half-width bar across the window midpoint.
        let window = app.windows.firstMatch.frame
        let hasCompanion = tabletop || abs(backPosition.midX - window.midX) > window.width * 0.15
        if selection.exists { XCTAssertTrue(selection.isSelected) }

        let flatLandscape = hasCompanion && !tabletop && !app.buttons["bookSwapSides"].exists
        toolsMenu.tap()
        capture("menu", showing: menuItems["Watch"])
        XCTAssertEqual(menuItems["Hide Side Panel"].exists, flatLandscape)
        XCTAssertFalse(menuItems["Show Side Panel"].exists)
        XCTAssertEqual(menuItems["TV Controls"].exists, !hasCompanion)
        var previousY = -CGFloat.infinity
        for item in ["Keyboard", "Number pad", "TV Apps", "Watch"] {
            let entry = menuItems[item]
            XCTAssertTrue(entry.isHittable, item)
            XCTAssertGreaterThan(entry.frame.midY, previousY, item)
            previousY = entry.frame.midY
        }
        if navigationOnly { return }
        menuItems["Watch"].tap()
        capture("watch", showing: app.buttons["All apps"])
        let exitWatch = app.buttons["watchReturnToRemote"]
        XCTAssertEqual(app.buttons.matching(identifier: "watchReturnToRemote").count, 1)
        assertWatchShortcut()
        XCTAssertTrue(exitWatch.isHittable)
        XCTAssertGreaterThanOrEqual(exitWatch.frame.height, 44)
        XCTAssertEqual(exitWatch.label, "Close Watch")
        XCTAssertLessThan(exitWatch.frame.maxY, app.buttons["All apps"].frame.minY)
        if hasCompanion {
            assertGestureBack("lgCursorBack", below: cursor)
            XCTAssertEqual(app.buttons["lgCursorBack"].frame, backPosition)
        }
        if tabletop {
            XCTAssertTrue(app.buttons["watchLibrarySetup"].isHittable)
            XCTAssertTrue(home.isHittable)
            XCTAssertTrue(selection.isHittable)
            XCTAssertEqual(cursor.frame, panel)
            XCTAssertGreaterThan(home.frame.minY, app.buttons["watchReturnToRemote"].frame.maxY)
            XCTAssertLessThan(home.frame.maxY, cursor.frame.minY)
        }
        app.buttons["watchReturnToRemote"].tap()
        XCTAssertTrue(cursor.wait(for: \.isHittable, toEqual: true, timeout: 5))

        openTool("TV Apps")
        capture("apps", showing: app.buttons["Open YouTube"])
        let notice = app.staticTexts["suggestedAppsNotice"]
        XCTAssertTrue(notice.isHittable)
        XCTAssertLessThan(notice.frame.maxY, app.buttons["Open YouTube"].frame.minY)
        if orientation.isLandscape && ProcessInfo.processInfo.environment["OPEN_REMOTE_DUO_POSTURE"] == "closed" {
            XCTAssertEqual(app.buttons["Open Netflix"].frame.minY, app.buttons["Open YouTube"].frame.minY, accuracy: 1)
            XCTAssertTrue(app.buttons["Open Max"].isHittable)
        }
        if hasCompanion {
            assertGestureBack("lgCursorBack", below: cursor)
            XCTAssertEqual(app.buttons["lgCursorBack"].frame, backPosition)
        }
        if tabletop {
            XCTAssertTrue(home.isHittable)
            XCTAssertTrue(selection.isHittable)
            XCTAssertEqual(cursor.frame, panel)
        }
        assertToolHeader("Close TV Apps")
        XCTAssertEqual(app.buttons["appsToggleWidth"].exists, flatLandscape)
        XCTAssertLessThanOrEqual(app.buttons["closeRemoteTool"].frame.maxY, app.buttons["Open YouTube"].frame.minY)
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(cursor.wait(for: \.isHittable, toEqual: true, timeout: 5))

        openTool("Number pad")
        capture("numbers", showing: app.buttons["0"])
        if hasCompanion {
            assertGestureBack("lgCursorBack", below: cursor)
            XCTAssertEqual(app.buttons["lgCursorBack"].frame, backPosition)
        }
        assertToolHeader("Close number pad")
        XCTAssertTrue(toolsMenu.isHittable)
        XCTAssertGreaterThanOrEqual(app.buttons["0"].frame.height, 43.9)
        XCTAssertTrue(app.buttons["Back"].firstMatch.exists)
        if selection.exists { XCTAssertEqual(selection.isSelected, cursor.exists && cursor.isHittable) }
        if shortcuts[3].exists { XCTAssertTrue(shortcuts[3].isSelected) }
        let done = app.buttons["closeRemoteTool"]
        XCTAssertLessThanOrEqual(done.frame.maxY, app.buttons["1"].frame.minY + 1)
        done.tap()
        XCTAssertTrue(cursor.wait(for: \.isHittable, toEqual: true, timeout: 5))

        openTool("Keyboard")
        capture("keyboard", showing: app.keyboards.firstMatch)
        assertToolHeader("Close Keyboard")
        if app.buttons["liveKeyboardSheetOK"].exists {
            app.buttons["closeRemoteTool"].tap()
        } else {
            XCTAssertTrue(toolsMenu.isHittable)
            if selection.exists { XCTAssertFalse(selection.isSelected) }
            if shortcuts[1].exists { XCTAssertTrue(shortcuts[1].isSelected) }
            let ok = app.buttons["OK"]
            if ok.exists {
                XCTAssertTrue(ok.isHittable)
                print("Keyboard D-pad diameter in points: \(ok.frame.width / 0.4)")
                XCTAssertFalse(ok.frame.intersects(app.buttons["Clear typed text"].frame))
            }
            done.tap()
        }
        XCTAssertTrue(cursor.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(done.exists)
        if selection.exists { XCTAssertTrue(selection.isSelected) }
    }

    func testLandscapeToolsAndAppsWidth() throws {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        let duo = ProcessInfo.processInfo.environment["OPEN_REMOTE_DUO_POSTURE"] == "flat-landscape"
        device.orientation = duo ? .portrait : .landscapeLeft
        let args = ["-demoLayoutProfile", UUID().uuidString, "-padMode", "standard",
                    "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launch(openMode: false, logInput: false, additionalArguments: args)
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(RemoteWindowLayout(size: window.size, division: nil).fitsSideBySideRemote &&
                          !app.buttons["bookSwapSides"].exists, "Requires an undivided wide window.")
        let close = app.buttons["closeRemoteTool"]
        let toggle = app.buttons["appsToggleWidth"]
        let tile = app.buttons["Open YouTube"]
        let remote = app.buttons["OK"]
        let home = app.buttons["Home"]
        let originalRow = navigationBack.frame.union(home.frame)
        XCTAssertGreaterThan(originalRow.width, window.width * 0.65)

        func checkApps(expanded: Bool, file: StaticString = #filePath, line: UInt = #line) {
            assertToolHeader("Close TV Apps", file: file, line: line)
            XCTAssertTrue(toggle.isHittable, file: file, line: line)
            XCTAssertTrue(tile.isHittable, file: file, line: line)
            XCTAssertEqual(toggle.label, expanded ? "Show TV Apps side by side" : "Expand TV Apps", file: file, line: line)
            XCTAssertEqual(toggle.frame.midY, close.frame.midY, accuracy: 1, file: file, line: line)
            XCTAssertGreaterThanOrEqual(toggle.frame.width, 43.9, file: file, line: line)
            XCTAssertFalse(toggle.frame.intersects(close.frame), file: file, line: line)
            XCTAssertLessThanOrEqual(close.frame.maxY, tile.frame.minY, file: file, line: line)
            XCTAssertEqual(remote.exists, !expanded, file: file, line: line)
            XCTAssertEqual(toolsMenu.exists, !expanded, file: file, line: line)
            let tv = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Living Room TV"))
            XCTAssertTrue(tv.firstMatch.exists, file: file, line: line)
            if duo { XCTAssertTrue(app.buttons["Volume up"].isHittable, file: file, line: line) }
        }

        openTool("TV Apps")
        checkApps(expanded: false)
        let split = navigationBack.frame.union(home.frame)
        captureKeyboard("apps-side-by-side")
        toggle.tap()
        checkApps(expanded: true)
        captureKeyboard("apps-full-width")
        toggle.tap()
        checkApps(expanded: false)
        XCTAssertEqual(navigationBack.frame.union(home.frame), split)
        toggle.tap()
        close.tap()
        XCTAssertEqual(navigationBack.frame.union(home.frame), originalRow)

        app.terminate()
        launch(openMode: false, logInput: false, additionalArguments: args)
        openTool("TV Apps")
        checkApps(expanded: true)
        tile.tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
        XCTAssertEqual(navigationBack.frame.union(home.frame), originalRow)
        openTool("Show Side Panel")
        XCTAssertTrue(app.buttons["Mute"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        captureKeyboard("tv-controls")
        openTool("Number pad")
        assertToolHeader("Close number pad")
        XCTAssertEqual(navigationBack.frame.union(home.frame), split)
        XCTAssertTrue(app.buttons["0"].isHittable)
        XCTAssertTrue(remote.isHittable)
        captureKeyboard("number-pad")
        openTool("Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertToolHeader("Close Keyboard")
        XCTAssertTrue(toolsMenu.isHittable)
        XCTAssertTrue(app.buttons["keyboardInput-live"].isSelected)
        captureKeyboard("keyboard-live")
        app.buttons["keyboardInput-compose"].tap()
        let field = app.textFields["Search or type…"]
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        tapSystemKey("d", on: app.keyboards.firstMatch)
        captureKeyboard("keyboard-compose")
        let play = app.buttons["Play or pause"]
        let picker = app.buttons["keyboardInput-live"].frame.union(app.buttons["keyboardInput-compose"].frame)
        if play.exists {
            XCTAssertTrue(play.isHittable)
            XCTAssertGreaterThanOrEqual(play.frame.height, 43.9)
            // Playback can sit beside the picker on a wide phone.
            XCTAssertFalse(play.frame.intersects(picker))
        }
        XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        close.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(navigationBack.frame.union(home.frame), split)
    }

    func testClosingAppsRestoresRemoteAndModeMenu() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: ["-demoLGCursor", "YES", "-padMode", "cursor"])
        openTool("Number pad")
        openTool("Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 6))
        openTool("TV Apps")
        XCTAssertTrue(app.buttons["Open YouTube"].waitForExistence(timeout: 5))
        assertToolHeader("Close TV Apps")
        let close = app.buttons["closeRemoteTool"]
        XCTAssertLessThanOrEqual(close.frame.maxY, app.buttons["Open YouTube"].frame.minY)
        close.tap()

        let cursor = app.buttons["lgCursorTouchpad"]
        XCTAssertTrue(cursor.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["remoteMode-cursor"].isSelected)
        assertGestureBack("lgCursorBack", below: cursor)
        assertRemoteMenu()
        openTool("Number pad")
        XCTAssertTrue(app.buttons["0"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        close.tap()
        XCTAssertTrue(cursor.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testWatchSetupSurvivesRotation() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, watch: true, additionalArguments: ["-plex.enabled", "YES"])
        let setup = app.buttons["watchLibrarySetup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        setup.tap()
        let address = app.textFields["plexServerAddress"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("192.0.2.8")
        device.orientation = .landscapeLeft
        XCTAssertTrue(address.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(address.value as? String, "192.0.2.8")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                address.frame.maxY <= keyboard.frame.minY && address.frame.minY >= self.app.navigationBars.firstMatch.frame.maxY
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
        }
        captureKeyboard("rotated-setup")
        app.navigationBars["Media servers"].buttons["Done"].tap()
        XCTAssertTrue(address.waitForNonExistence(timeout: 5))
    }

    func testStartupToolWinsOverRememberedWatchPage() {
        launch(openMode: false, watch: true, additionalArguments: ["-padMode", "keypad"])
        let zero = app.buttons["0"]
        XCTAssertTrue(zero.wait(for: \.isHittable, toEqual: true, timeout: 5))
        captureKeyboard("restored-numbers")
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(app.buttons["OK"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        openTool("Watch")
        app.buttons["watchReturnToRemote"].tap()
        XCTAssertFalse(zero.exists)
    }

    func testClosingAllAppsReturnsToWatchBeforeRemote() throws {
        try checkClosingAllApps(orientation: .portrait)
    }

    func testClosingAllAppsInLeftCompanionPane() throws {
        try checkClosingAllApps(orientation: .landscapeLeft, remoteOnRight: true)
    }

    private func checkClosingAllApps(orientation: UIDeviceOrientation, remoteOnRight: Bool = false) throws {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = orientation
        launch(openMode: false, watch: true, additionalArguments: [
            "-padMode", "standard", "-demoLayoutProfile", UUID().uuidString,
            "-ipad.remoteOnRight", remoteOnRight ? "YES" : "NO"
        ])
        let apps = app.buttons["All apps"]
        XCTAssertTrue(apps.wait(for: \.isHittable, toEqual: true, timeout: 5))
        if remoteOnRight {
            try XCTSkipUnless(app.buttons["watchToggleWidth"].exists, "Requires a side-by-side layout.")
        }
        let watchPane = app.scrollViews.containing(.button, identifier: "All apps").firstMatch
        let watchClose = app.buttons["watchReturnToRemote"]
        XCTAssertEqual(watchClose.label, "Close Watch")
        XCTAssertLessThan(watchClose.frame.maxY, apps.frame.minY)
        XCTAssertGreaterThan(watchClose.frame.midX, watchPane.frame.midX)
        // Duo's side toolbar can shift the divider away from the window midpoint.
        if remoteOnRight { XCTAssertLessThanOrEqual(watchClose.frame.maxX, navigationBack.frame.minX) }
        captureKeyboard(remoteOnRight ? "watch-left" : "watch-portrait")
        apps.tap()
        let tile = app.buttons["Open YouTube"]
        XCTAssertTrue(tile.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertToolHeader("Close TV Apps")
        let appsPane = app.scrollViews.containing(.button, identifier: "Open YouTube").firstMatch
        let close = app.buttons["closeRemoteTool"]
        XCTAssertGreaterThan(close.frame.midX, appsPane.frame.midX)
        XCTAssertLessThanOrEqual(close.frame.maxY, tile.frame.minY)
        captureKeyboard(remoteOnRight ? "apps-left" : "apps-portrait")
        let presentedAsSheet = tvAppsSheet.exists
        if remoteOnRight {
            XCTAssertFalse(presentedAsSheet)
            XCTAssertLessThanOrEqual(close.frame.maxX, navigationBack.frame.minX)
        }
        if presentedAsSheet {
            let tvName = tvAppsSheet.staticTexts["Living Room TV"]
            XCTAssertLessThanOrEqual(tvName.frame.maxX, close.frame.minX)
            XCTAssertLessThanOrEqual(tvName.frame.maxY, close.frame.maxY + 1)
        }
        close.tap()
        XCTAssertTrue(apps.wait(for: \.isHittable, toEqual: true, timeout: 5))
        if presentedAsSheet && UIDevice.current.userInterfaceIdiom == .phone {
            apps.tap()
            let sheetClose = tvAppsSheet.buttons["closeRemoteTool"]
            XCTAssertTrue(sheetClose.wait(for: \.isHittable, toEqual: true, timeout: 5))
            let start = tvAppsSheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: sheetClose.frame.midY - tvAppsSheet.frame.minY))
            let end = tvAppsSheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            start.press(forDuration: 0.08, thenDragTo: end)
            XCTAssertTrue(apps.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        watchClose.tap()
        XCTAssertTrue(toolsMenu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["remoteMode-standard"].isSelected)
    }

    func testTVAppsSheetFitsLargestText() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        let name = "Bedroom Roku Streaming Stick Plus"
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoSheet", "apps", "-demoTVName", name,
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue
        ])
        let close = tvAppsSheet.buttons["closeRemoteTool"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        captureKeyboard("apps-largest-text")
        let title = tvAppsSheet.staticTexts["TV Apps"].frame
        let tvName = tvAppsSheet.staticTexts[name].frame
        XCTAssertGreaterThanOrEqual(title.minY, close.frame.minY - 1)
        XCTAssertLessThanOrEqual(title.maxY, tvName.minY + 1)
        // One line of the largest caption can already be taller than the Close button.
        XCTAssertGreaterThan(tvName.height, 2 * close.frame.height)
        XCTAssertLessThanOrEqual(tvName.maxX, close.frame.minX)
        XCTAssertLessThanOrEqual(tvName.maxY, tvAppsSheet.buttons["Open YouTube"].frame.minY)
        close.tap()
        XCTAssertTrue(toolsMenu.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testLandscapeBufferedKeyboardSwitchesToCompanionApps() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, additionalArguments: ["-demoBufferedKeyboard", "YES", "-padMode", "standard"])
        openTool("Keyboard")
        let field = app.textFields["Search or type…"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["keyboardInput-live"].exists)
        // typeText temporarily hides the software keyboard and moves the menu
        // under the next tap. Exercise the same on-screen keys as a user.
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        for key in ["d", "u", "n", "e"] { tapSystemKey(key, on: keyboard) }
        let draft = field.value as? String
        XCTAssertEqual(draft?.lowercased(), "dune")
        openTool("TV Apps")
        let youtube = app.buttons["Open YouTube"]
        XCTAssertTrue(youtube.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let ok = app.buttons["OK"]
        XCTAssertTrue(ok.isHittable)
        XCTAssertFalse(ok.frame.intersects(youtube.frame))
        captureKeyboard("apps-from-keyboard")
        openTool("Keyboard")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, draft)
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(keyboardLog.label, "0:None")
    }

    func testFoldedDuoClosesInlineKeyboardAfterRotation() throws {
        try requireDuoPosture("closed")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        openTool("Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        assertToolHeader("Close Keyboard")
        assertDuoVolume()
        device.orientation = .portrait
        let done = app.buttons["closeRemoteTool"].firstMatch
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 5))
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["remoteMode-standard"].isSelected)
        captureKeyboard("after-done")
    }

    func testTabletopBufferedWatchRotationKeepsLiveTypingHidden() throws {
        try requireDuoPosture("tabletop")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard", "-demoBufferedKeyboard", "YES"])
        let field = app.textFields["Search or type…"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Documentaries")
        tabletopTypingWatch.tap()
        device.orientation = .portrait
        XCTAssertTrue(app.buttons["All apps"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["keyboardInput-live"].exists)
        XCTAssertTrue(app.buttons["OK"].isHittable)
        captureKeyboard("book-watch")
        app.buttons["All apps"].tap()
        openTool("Keyboard")
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(field.value as? String, "Documentaries")
        XCTAssertFalse(app.buttons["keyboardInput-live"].exists)
        captureKeyboard("book-buffered")
    }

    func testWatchSetupAndRecentLaunch() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false)
        openTool("TV Apps")
        app.buttons["Open YouTube"].tap()
        openTool("Watch")
        XCTAssertTrue(app.buttons["All apps"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["RECENT APPS"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Open YouTube").count, 1)
        app.buttons["All apps"].tap()
        app.buttons["Open Hulu"].tap()
        XCTAssertTrue(app.staticTexts["RECENT APPS"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Hulu"].isHittable)
        XCTAssertTrue(app.staticTexts["FAVORITES"].exists)
        captureKeyboard("Watch after a demo launch")
        app.buttons["watchLibrarySetup"].tap()
        XCTAssertTrue(app.navigationBars["Media servers"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["plexEnabled"].exists)
        captureKeyboard("Watch library setup")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["All apps"].isHittable)
        app.buttons["Open Hulu"].press(forDuration: 1)
        app.buttons["Remove from Recents"].tap()
        XCTAssertTrue(app.buttons["Open Hulu"].waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["RECENT APPS"].exists)
        XCTAssertTrue(app.buttons["Open YouTube"].isHittable)
        app.buttons["All apps"].tap()
        XCTAssertTrue(app.buttons["Open Hulu"].waitForExistence(timeout: 5))
    }

    func testHapticFeedbackSettingReflectsTheConfiguredPreference() {
        for value in ["NO", "YES"] {
            launch(openMode: false, additionalArguments: ["-demoSheet", "settings", "-haptics.enabled", value])
            let haptics = app.switches["Haptic Feedback"]
            XCTAssertTrue(haptics.waitForExistence(timeout: 5))
            XCTAssertEqual(haptics.value as? String, value == "YES" ? "1" : "0")
            app.terminate()
        }
    }

    func testFirstRemoteGuideAfterPairingASavedTVCanBeSkippedAndReopened() {
        let arguments = ["-demoGuideTestProfile", UUID().uuidString]
        launch(openMode: false, additionalArguments: arguments + ["-demoUnpaired", "YES"])
        let offer = app.buttons["firstRemoteGuide"]
        let pair = app.buttons["Pair"]
        XCTAssertTrue(pair.waitForExistence(timeout: 5))
        XCTAssertFalse(offer.exists)
        pair.tap()
        let code = app.textFields["Pairing code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.typeText("123456")
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        app.buttons["skipRemoteGuide"].tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
        selectMode("eyesFree", title: "Joystick")
        XCTAssertTrue(app.staticTexts["Drag to move · Tap for OK"].exists)

        app.terminate()
        launch(additionalArguments: arguments)
        XCTAssertFalse(app.buttons["firstRemoteGuide"].exists)

        app.buttons["Settings"].tap()
        let help = app.buttons["remoteGuideInSettings"]
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        XCTAssertTrue(app.navigationBars["How to use the remote"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Use the joystick"].exists)
    }

    func testPairingExplainsTheCodeBeforeTheUserStarts() {
        launch(openMode: false, additionalArguments: ["-demoUnpaired", "YES"])
        let explanation = app.staticTexts["Choose Pair, then enter the code shown on your TV."]
        XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["Pairing code"].exists)
        app.buttons["Pair"].tap()
        XCTAssertTrue(app.textFields["Pairing code"].waitForExistence(timeout: 5))
    }

    func testLocalizedPairingRemoteAndEnglishFallback() {
        let locales = [
            (language: "es", locale: "es_MX", pair: "Vincular", code: "Código de vinculación",
             connected: "Conectado", guide: "Cómo usar el control remoto", eyesFree: "Joystick", ready: "Listo"),
            (language: "ja", locale: "ja_JP", pair: "ペアリング", code: "ペアリングコード",
             connected: "接続済み", guide: "リモコンの使い方", eyesFree: "ジョイスティック", ready: "準備完了"),
            (language: "ko", locale: "ko_KR", pair: "페어링", code: "페어링 코드",
             connected: "연결됨", guide: "리모컨 사용법", eyesFree: "조이스틱", ready: "준비 완료"),
            (language: "de", locale: "de_DE", pair: "Koppeln", code: "Kopplungscode",
             connected: "Verbunden", guide: "So nutzt du die Fernbedienung", eyesFree: "Joystick", ready: "Bereit"),
            (language: "zh-Hans", locale: "zh_CN", pair: "配对", code: "配对代码",
             connected: "已连接", guide: "遥控器使用指南", eyesFree: "摇杆", ready: "就绪"),
            (language: "zh-Hant", locale: "zh_TW", pair: "配對", code: "配對代碼",
             connected: "已連線", guide: "遙控器使用說明", eyesFree: "搖桿", ready: "就緒"),
            (language: "fr", locale: "fr_FR", pair: "Pair", code: "Pairing code",
             connected: "Connected", guide: "How to use the remote", eyesFree: "Joystick", ready: "Ready"),
        ]
        for entry in locales {
            XCTContext.runActivity(named: entry.language) { _ in
                launch(openMode: false, additionalArguments: [
                    "-AppleLanguages", "(\(entry.language))", "-AppleLocale", entry.locale,
                    "-padMode", "standard", "-demoUnpaired", "YES",
                    "-demoGuideTestProfile", UUID().uuidString,
                ])
                defer { app.terminate() }

                let pair = app.buttons[entry.pair]
                XCTAssertTrue(pair.waitForExistence(timeout: 5))
                pair.tap()
                let code = app.textFields[entry.code]
                XCTAssertTrue(code.waitForExistence(timeout: 5))
                if entry.language == "ko" {
                    XCTAssertTrue(app.staticTexts["코드에는 숫자 0–9와 영문자 A–F를 사용해요."].isHittable)
                }
                captureKeyboard("Pairing \(entry.language)")
                code.typeText("123456")

                let skip = app.buttons["skipRemoteGuide"]
                XCTAssertTrue(skip.waitForExistence(timeout: 5))
                XCTAssertEqual(app.buttons["firstRemoteGuide"].label, entry.guide)
                captureKeyboard("First connection \(entry.language)")
                skip.tap()
                XCTAssertTrue(app.staticTexts[entry.connected].waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts["Living Room TV"].firstMatch.exists)
                let ok = app.buttons["OK"]
                XCTAssertTrue(ok.isHittable)
                captureKeyboard("Remote \(entry.language)")
                ok.tap()
                XCTAssertEqual(keyboardLog.label, "1:OK")

                selectMode("eyesFree", title: entry.eyesFree)
                XCTAssertTrue(stick.waitForExistence(timeout: 5))
                XCTAssertEqual(stick.value as? String, entry.ready)
                captureKeyboard("Joystick \(entry.language)")
            }
        }
    }

    func testRokuOptionsAndDeviceSpecificControls() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { if original.isValidInterfaceOrientation { device.orientation = original } }
        device.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        for player in [false, true] {
            launch(openMode: false, sideBySide: true, additionalArguments: [
                "-padMode", "standard", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                player ? "-demoRokuPlayer" : "-demoRokuTV", "YES",
            ])
            let options = app.buttons["Options"]
            XCTAssertTrue(options.wait(for: \.isHittable, toEqual: true, timeout: 6))
            XCTAssertEqual(app.buttons.matching(identifier: "Options").count, 1)
            XCTAssertFalse(app.buttons["Menu"].exists)
            XCTAssertFalse(app.buttons["Info"].exists)
            XCTAssertTrue(app.buttons["Search"].isHittable)
            for name in ["Power", "Channel up", "Channel down", "Volume up", "Volume down", "Mute", "TV Tuner"] {
                XCTAssertEqual(app.buttons[name].exists, !player, name)
            }
            let search = app.buttons["Search"].frame
            XCTAssertEqual(options.frame.maxY, search.maxY, accuracy: 1)
            if !player {
                XCTAssertEqual(options.frame.minY, app.buttons["TV Tuner"].frame.minY, accuracy: 1)
            }
            captureKeyboard(player ? "roku-player" : "roku-tv")
            options.tap()
            XCTAssertEqual(keyboardLog.label, "1:Info")
            app.terminate()
        }
    }

    func testLGSearchMatchesAndroidTVControlsAndSendsOnePress() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { if original.isValidInterfaceOrientation { device.orientation = original } }
        device.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        let arguments = ["-padMode", "standard", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launch(openMode: false, logInput: false, sideBySide: true, additionalArguments: arguments + ["-demoLGCursor", "NO"])
        XCTAssertTrue(app.buttons["Input"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        assertUtilityColumnAlignment()
        let input = app.buttons["Input"].frame
        let search = app.buttons["Search"].frame
        captureKeyboard("android-controls")
        app.terminate()

        launch(openMode: false, logInput: true, sideBySide: true, additionalArguments: arguments + ["-demoLGCursor", "YES"])
        XCTAssertTrue(app.buttons["Search"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        for (name, reference) in [("Input", input), ("Search", search)] {
            let frame = app.buttons[name].frame
            XCTAssertEqual(frame.width, reference.width, accuracy: 1)
            XCTAssertEqual(frame.height, reference.height, accuracy: 1)
        }
        app.buttons["Search"].tap()
        XCTAssertEqual(keyboardLog.label, "1:Search")
        XCTAssertFalse(app.buttons["tvInput-HDMI_1"].exists)
    }

    func testLGInputPicker() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { if original.isValidInterfaceOrientation { device.orientation = original } }
        device.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        launch(openMode: false, logInput: false, sideBySide: true, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "standard", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ])
        let input = app.buttons["Input"]
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(app.buttons["Menu"].isHittable)
        XCTAssertTrue(app.buttons["Info"].isHittable)
        assertUtilityColumnAlignment()
        captureKeyboard("lg-controls")
        input.tap()

        let first = app.buttons["tvInput-HDMI_1"]
        let second = app.buttons["tvInput-HDMI_2"]
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(first.label.contains("Apple TV"))
        XCTAssertTrue(second.label.contains("HDMI 2"))
        XCTAssertFalse(second.isSelected)
        XCTAssertTrue(app.buttons["tvInput-HDMI_4"].isHittable)
        assertToolHeader("Close TV Inputs")
        captureKeyboard("lg-picker")
        second.tap()
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        input.tap()
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(first.isSelected)
        captureKeyboard("lg-switched")
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testLGInputPickerFromCursorTools() {
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "cursor", "-demo.default.remote.fullWidth.cursor", "YES",
        ])
        XCTAssertTrue(app.buttons["lgCursorSettings"].waitForExistence(timeout: 5))
        let input = app.buttons["Input"]
        let usesPopover = !input.exists || !input.isHittable
        if usesPopover { openTool("TV Controls") }
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertUtilityColumnAlignment()
        captureKeyboard("lg-cursor-controls")
        input.tap()
        let first = app.buttons["tvInput-HDMI_1"]
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(first.isSelected)
        captureKeyboard("lg-cursor")
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 5))
        if usesPopover { XCTAssertTrue(app.buttons["Close TV Controls"].isHittable) }
    }

    func testCursorSettingsAreOnDemandAndTouchpadRemainsAvailable() {
        launch(openMode: false, additionalArguments: ["-demoLGCursor", "YES", "-padMode", "cursor"])
        let settings = app.buttons["lgCursorSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let touchpad = app.descendants(matching: .any).matching(identifier: "lgCursorTouchpad").firstMatch
        XCTAssertTrue(touchpad.isHittable)
        assertCursorHintInside(touchpad)
        XCTAssertFalse(app.buttons["Click"].exists)
        XCTAssertFalse(app.sliders["Cursor speed"].exists)
        XCTAssertFalse(app.switches["Reverse scrolling"].exists)
        captureKeyboard("LG cursor instructions inside the touchpad")

        settings.tap()
        let sheet = app.navigationBars["Cursor Settings"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["Cursor speed"].isHittable)
        XCTAssertTrue(app.switches["Reverse scrolling"].isHittable)
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(touchpad.isHittable)
        XCTAssertFalse(app.buttons["Click"].exists)
    }

    func testSwitchPersistentModes() {
        launch(openMode: false)
        selectMode("eyesFree", title: "Joystick")
        XCTAssertTrue(stick.waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Eyes-free remote"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        selectMode("standard", title: "D-pad")
        XCTAssertFalse(stick.exists)
    }

    func testTVAppsOpenOnDemandAndReturnToTheSameRemote() {
        launch()
        let apps = app.staticTexts["TV Apps"]
        XCTAssertFalse(apps.exists)
        XCTAssertTrue(toolsMenu.isHittable)
        XCTAssertFalse(app.buttons["Open YouTube"].exists)

        openTool("TV Apps")
        XCTAssertTrue(apps.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open YouTube"].exists)

        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(stick.waitForExistence(timeout: 5))
        XCTAssertEqual(log.label, "0:None")

        openTool("TV Apps")
        let youtube = app.buttons["Open YouTube"]
        XCTAssertTrue(youtube.waitForExistence(timeout: 5))
        youtube.tap()
        XCTAssertTrue(stick.waitForExistence(timeout: 5))
        XCTAssertFalse(apps.exists)
    }

    func testBookControlsSwapSidesAndRememberTheMainRemote() throws {
        try requireDuoPosture("book")
        launch()
        let swap = app.buttons["bookSwapSides"]
        XCTAssertTrue(swap.waitForExistence(timeout: 5))

        let remoteStartedOnLeft = stick.frame.midX < swap.frame.midX
        let volume = app.buttons["Volume up"]
        XCTAssertTrue(volume.isHittable)
        assertDuoVolume()
        let volumePosition = volume.frame
        let tvPickers = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Living Room TV"))
        let tv = tvPickers.firstMatch
        XCTAssertEqual(tvPickers.count, 1)
        XCTAssertTrue(tv.label.contains("Connected"))
        XCTAssertLessThan(tv.frame.maxY, volume.frame.minY)
        XCTAssertEqual(stick.frame.midX < tv.frame.midX, remoteStartedOnLeft)
        captureKeyboard("Book TV picker on the \(remoteStartedOnLeft ? "right" : "left")")
        swap.tap()
        defer {
            if swap.isHittable && (stick.frame.midX < swap.frame.midX) != remoteStartedOnLeft { swap.tap() }
        }
        XCTAssertEqual(stick.frame.midX < swap.frame.midX, !remoteStartedOnLeft)
        XCTAssertEqual(log.label, "0:None")
        assertDuoVolume()
        XCTAssertEqual(volume.frame, volumePosition)
        XCTAssertEqual(stick.frame.midX < tv.frame.midX, !remoteStartedOnLeft)
        captureKeyboard("Book TV picker on the \(remoteStartedOnLeft ? "left" : "right")")
        tv.tap()
        let devices = app.navigationBars["TVs"]
        XCTAssertTrue(devices.waitForExistence(timeout: 5))
        devices.buttons["Done"].tap()
        volume.tap()
        XCTAssertEqual(log.label, "1:Volume up")

        app.terminate()
        launch()
        XCTAssertTrue(swap.waitForExistence(timeout: 5))
        XCTAssertEqual(stick.frame.midX < swap.frame.midX, !remoteStartedOnLeft)
        XCTAssertEqual(app.buttons["Volume up"].frame, volumePosition)
        XCTAssertEqual(stick.frame.midX < tv.frame.midX, !remoteStartedOnLeft)
        XCTAssertEqual(log.label, "0:None")
    }

    func testBookDPadRowStaysFixedWhileBrowsing() throws {
        try requireDuoPosture("book")
        // Without Cursor, the narrower side has just enough room for English captions.
        for right in [true, false] {
            launch(openMode: false, logInput: false, additionalArguments: [
                "-padMode", "standard", "-demoLGCursor", "NO", "-duo.bookRemoteOnRight", right ? "YES" : "NO",
                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
            ])
            let swap = app.buttons["bookSwapSides"]
            XCTAssertTrue(swap.waitForExistence(timeout: 5))
            XCTAssertEqual(navigationBack.frame.midX > swap.frame.midX, right)
            let row = [navigationBack] + modeControls.filter(\.exists) + [toolsMenu, app.buttons["Home"]]
            let positions = row.map(\.frame)
            let side = right ? "right" : "left"
            captureKeyboard("book-\(side)-remote")

            for browser in ["Watch", "TV Apps"] {
                openTool(browser)
                let close = app.buttons[browser == "Watch" ? "watchReturnToRemote" : "closeRemoteTool"]
                XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
                XCTAssertEqual(row.map(\.frame), positions, browser)
                XCTAssertFalse(app.buttons["TV Controls"].exists)
                XCTAssertFalse(app.buttons["appsToggleWidth"].exists)
                XCTAssertFalse(app.buttons["watchToggleWidth"].exists)
                captureKeyboard("book-\(side)-\(browser)")

                openTool("TV Controls")
                XCTAssertTrue(app.popovers.buttons["Mute"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                app.buttons["Close TV Controls"].tap()
                XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
                close.tap()
                XCTAssertTrue(swap.waitForExistence(timeout: 5))
                XCTAssertEqual(row.map(\.frame), positions, browser)
            }
            app.terminate()
        }
    }

    func testBookWatchAndAppsStayOppositeActiveRemote() throws {
        try requireDuoPosture("book")
        launch()
        let swap = app.buttons["bookSwapSides"]
        XCTAssertTrue(swap.waitForExistence(timeout: 5))
        let initialRemoteIsOnLeft = stick.frame.midX < swap.frame.midX
        let remote = app.buttons["watchReturnToRemote"]
        let watchTitle = app.staticTexts["Watch"].firstMatch
        let allApps = app.buttons["All apps"]
        let appsTitle = app.staticTexts["TV Apps"].firstMatch
        let youtube = app.buttons["Open YouTube"]

        defer {
            if swap.isHittable && (stick.frame.midX < swap.frame.midX) != initialRemoteIsOnLeft { swap.tap() }
        }
        for remoteIsOnLeft in [initialRemoteIsOnLeft, !initialRemoteIsOnLeft] {
            let remoteFrame = stick.frame
            func assertInCompanion(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
                XCTAssertTrue(element.isHittable, file: file, line: line)
                if remoteIsOnLeft {
                    XCTAssertGreaterThan(element.frame.minX, remoteFrame.maxX, file: file, line: line)
                } else {
                    XCTAssertLessThan(element.frame.maxX, remoteFrame.minX, file: file, line: line)
                }
            }

            assertRemoteMenu()
            XCTAssertFalse(allApps.exists)
            openTool("Watch")
            XCTAssertTrue(allApps.waitForExistence(timeout: 5))
            assertInCompanion(watchTitle)
            assertInCompanion(allApps)
            assertInCompanion(remote)
            XCTAssertEqual(remote.label, "Close Watch")
            assertWatchShortcut()
            assertGestureBack("eyesFreeBack", below: stick)
            XCTAssertEqual(stick.frame, remoteFrame)
            XCTAssertFalse(swap.exists)
            let beforeTap = count
            stick.tap()
            XCTAssertEqual(log.label, "\(beforeTap + 1):OK")
            captureKeyboard("Book Watch on the \(remoteIsOnLeft ? "right" : "left")")

            allApps.tap()
            XCTAssertTrue(appsTitle.waitForExistence(timeout: 5))
            assertInCompanion(youtube)
            assertGestureBack("eyesFreeBack", below: stick)
            XCTAssertEqual(stick.frame, remoteFrame)
            stick.tap()
            XCTAssertEqual(log.label, "\(beforeTap + 2):OK")
            captureKeyboard("Book TV Apps on the \(remoteIsOnLeft ? "right" : "left")")
            XCTAssertFalse(app.buttons["appsToggleWidth"].exists)
            app.buttons["closeRemoteTool"].tap()
            XCTAssertTrue(allApps.waitForExistence(timeout: 5))
            remote.tap()
            XCTAssertTrue(swap.waitForExistence(timeout: 5))

            openTool("TV Apps")
            XCTAssertTrue(appsTitle.waitForExistence(timeout: 5))
            assertInCompanion(youtube)
            assertGestureBack("eyesFreeBack", below: stick)
            XCTAssertEqual(stick.frame, remoteFrame)
            XCTAssertFalse(tvAppsSheet.exists)
            youtube.tap()
            XCTAssertTrue(swap.waitForExistence(timeout: 5))
            swap.tap()
        }
        XCTAssertEqual(stick.frame.midX < swap.frame.midX, initialRemoteIsOnLeft)
    }

    func testIPadHeaderAndTrackpadBackUseAvailableSpace() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(logInput: false, sideBySide: true)

        let initialFrame = app.frame
        let power = app.buttons["Power"]
        let back = app.buttons["eyesFreeBack"]
        for orientation: UIDeviceOrientation in [.portrait, .landscapeRight] {
            device.orientation = orientation
            if orientation.isLandscape { waitForLandscapeIfExpected(initialFrame) }
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            XCTAssertTrue(back.isHittable)
            XCTAssertTrue(power.isHittable)
            let settings = app.buttons["Settings"]
            XCTAssertGreaterThan(power.frame.union(settings.frame).width, app.frame.width * 0.85)
            XCTAssertGreaterThan(power.frame.height, 48)
            assertRemoteMenu()
            assertGestureBack("eyesFreeBack", below: stick)
            if orientation.isLandscape {
                XCTAssertTrue(app.buttons["Volume up"].isHittable)
            } else {
                checkTVControlsInMore()
            }
            XCTAssertGreaterThanOrEqual(stick.frame.height, 259)
            XCTAssertGreaterThanOrEqual(back.frame.minY - stick.frame.maxY, 11)
            XCTAssertEqual(app.buttons["ipadSwapSides"].exists, orientation.isLandscape)
            assertIPadJoystickRowsMatchTrackpad()
            captureKeyboard(orientation == .portrait ? "iPad portrait joystick with Back" : "iPad landscape joystick with Back")
        }
    }

    private func assertIPadJoystickRowsMatchTrackpad() {
        let home = app.buttons["Home"]
        let bottomBack = app.buttons["eyesFreeBack"]
        XCTAssertTrue(toolsMenu.isHittable)
        XCTAssertTrue(home.isHittable)
        XCTAssertTrue(bottomBack.isHittable)
        XCTAssertEqual(navigationBack.frame.minX, stick.frame.minX, accuracy: 2)
        XCTAssertEqual(home.frame.maxX, stick.frame.maxX, accuracy: 2)
        XCTAssertEqual(bottomBack.frame.minX, stick.frame.minX, accuracy: 2)
        XCTAssertEqual(bottomBack.frame.maxX, stick.frame.maxX, accuracy: 2)
    }

    func testIPadLandscapeSharesControlsAcrossPadModes() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeRight
        launch(openMode: false, sideBySide: true, additionalArguments: ["-padMode", "standard"])

        let home = app.buttons["Home"]
        let dpad = app.buttons["OK"]
        let swap = app.buttons["ipadSwapSides"]
        let volume = app.buttons["Volume up"]
        XCTAssertTrue(dpad.waitForExistence(timeout: 5))
        let row = home.frame
        let mainWasOnLeft = dpad.frame.midX < volume.frame.midX
        for label in ["Menu", "Input", "Info", "Search", "Channel up", "Channel down",
                      "Volume up", "Volume down", "Mute", "Play or pause", "Fast forward"] {
            XCTAssertTrue(app.buttons[label].isHittable, label)
        }
        assertRemoteControlGrid()
        let gridWidth = app.buttons["Menu"].frame.union(app.buttons["Mute"].frame).width
        if app.windows.firstMatch.frame.width >= 1000 {
            XCTAssertGreaterThan(gridWidth, 300)
        }
        XCTAssertFalse(app.buttons["Pin on iPad"].exists)
        volume.tap()
        XCTAssertEqual(app.staticTexts["demoPadInputLog"].label, "1:Volume up")
        captureKeyboard("iPad landscape directional pad and TV Controls")

        selectMode("keypad", title: "Number pad")
        let digit = app.buttons["1"]
        XCTAssertTrue(digit.isHittable)
        XCTAssertTrue(dpad.isHittable)
        XCTAssertEqual(home.frame, row)
        XCTAssertEqual(dpad.frame.midX < digit.frame.midX, mainWasOnLeft)
        captureKeyboard("iPad landscape number pad opposite the D-pad")
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(swap.isHittable)
        swap.tap()
        defer {
            if swap.isHittable && (dpad.frame.midX < volume.frame.midX) != mainWasOnLeft { swap.tap() }
        }
        XCTAssertEqual(dpad.frame.midX < volume.frame.midX, !mainWasOnLeft)
        XCTAssertEqual(home.frame.minY, row.minY, accuracy: 2)

        openTool("TV Apps")
        XCTAssertTrue(app.buttons["Open YouTube"].waitForExistence(timeout: 5))
        XCTAssertTrue(dpad.isHittable)
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(volume.isHittable)
    }

    func testIPadPortraitTVControlsFitBelowThePad() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, additionalArguments: ["-padMode", "standard"])

        let menu = app.buttons["Menu"]
        let mute = app.buttons["Mute"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        assertRemoteControlGrid()
        XCTAssertLessThan(app.buttons["Down"].frame.maxY, menu.frame.minY)
        XCTAssertLessThan(mute.frame.maxY, app.windows.firstMatch.frame.maxY)
        XCTAssertFalse(app.buttons["TV Controls"].exists)
        captureKeyboard("iPad portrait directional pad and TV Controls")

        let settings = app.buttons["Settings"].frame
        selectMode("eyesFree", title: "Joystick")
        XCTAssertTrue(stick.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["Settings"].frame, settings)
        checkTVControlsInMore()
        selectMode("standard", title: "D-pad")
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        toolsMenu.tap()
        XCTAssertTrue(menuItems["Number pad"].waitForExistence(timeout: 5))
        XCTAssertFalse(menuItems["TV Controls"].exists)
        menuItems["Number pad"].tap()
        XCTAssertTrue(app.buttons["0"].isHittable)
        assertRemoteControlGrid()
        XCTAssertLessThan(app.buttons["0"].frame.maxY, menu.frame.minY)
        XCTAssertLessThan(app.buttons["closeRemoteTool"].frame.maxY, app.buttons["1"].frame.minY)
        XCTAssertTrue(mute.isHittable)
        captureKeyboard("iPad portrait number pad and TV Controls")
    }

    private func withCompactIPadWindow(heightFraction: CGFloat, check: (XCUIElement) throws -> Void) throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        defer { device.orientation = originalOrientation.isValidInterfaceOrientation ? originalOrientation : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, additionalArguments: ["-padMode", "standard"])

        let window = app.windows.firstMatch
        let home = app.buttons["Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        let fullFrame = window.frame
        func dragWindowCorner(to point: CGPoint) {
            let frame = window.frame
            let origin = window.coordinate(withNormalizedOffset: .zero)
            let corner = origin.withOffset(CGVector(dx: frame.width - 7, dy: frame.height - 7))
            let target = origin.withOffset(CGVector(dx: point.x - frame.minX, dy: point.y - frame.minY))
            corner.press(forDuration: 0.06, thenDragTo: target)
        }
        dragWindowCorner(to: CGPoint(x: fullFrame.minX + fullFrame.width * 0.56,
                                     y: fullFrame.minY + fullFrame.height * heightFraction))
        let compactFrame = window.frame
        defer { dragWindowCorner(to: CGPoint(x: fullFrame.maxX - 2, y: fullFrame.maxY - 2)) }
        try XCTSkipUnless(compactFrame.width < fullFrame.width - 30 && compactFrame.height < fullFrame.height - 30,
                          "Requires iPad Windowed Apps with a resizable app window.")
        try check(window)
    }

    func testIPadCompactKeyboardSheetRestoresDraftAfterClosing() throws {
        try withCompactIPadWindow(heightFraction: 0.84) { window in
            try XCTSkipUnless(window.frame.width < 640, "Requires the compact keyboard sheet.")
            openTool("Keyboard")
            let ok = app.buttons["liveKeyboardSheetOK"]
            XCTAssertTrue(ok.wait(for: \.isHittable, toEqual: true, timeout: 5))
            assertToolHeader("Close Keyboard")
            let close = app.buttons["closeRemoteTool"]
            XCTAssertLessThanOrEqual(close.frame.maxY, ok.frame.minY)
            captureKeyboard("compact-keyboard-live")
            app.buttons["keyboardInput-compose"].tap()
            let field = app.textFields["Search or type…"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText("Nature")
            XCTAssertLessThanOrEqual(close.frame.maxY, field.frame.minY)
            captureKeyboard("compact-keyboard-compose")
            close.tap()
            XCTAssertTrue(toolsMenu.wait(for: \.isHittable, toEqual: true, timeout: 5))
            openTool("Keyboard")
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, "Nature")
            close.tap()
            XCTAssertTrue(toolsMenu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
    }

    func testIPadCompactWindowKeepsEntireDirectionalPadVisible() throws {
        try withCompactIPadWindow(heightFraction: 0.37) { window in
            let home = app.buttons["Home"]
            var padFrame = CGRect.null
            for label in ["Up", "Down", "Left", "Right", "OK"] {
                let button = app.buttons[label]
                XCTAssertTrue(button.isHittable, label)
                padFrame = padFrame.union(button.frame)
            }
            XCTAssertGreaterThanOrEqual(padFrame.minY, home.frame.maxY)
            XCTAssertLessThanOrEqual(padFrame.maxY, window.frame.maxY)
            XCTAssertGreaterThanOrEqual(padFrame.height, 150)
            XCTAssertEqual(padFrame.midX, window.frame.midX, accuracy: 2)
            for label in ["Volume up", "Volume down", "Mute"] {
                let button = app.buttons[label]
                XCTAssertTrue(button.isHittable, label)
                XCTAssertGreaterThanOrEqual(button.frame.height, 44, label)
                XCTAssertFalse(padFrame.intersects(button.frame), label)
            }
            print("Compact iPad window: \(window.frame.size), directional pad: \(padFrame.size)")
            captureKeyboard("iPad compact window larger directional pad")
        }
    }

    func testIPadNativeKeyboardKeepsDPadAndModeRowInPlace() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        // Keep the pane count constant when comparing the Home position during typing.
        launch(openMode: false, sideBySide: true, additionalArguments: ["-padMode", "standard"])

        let home = app.buttons["Home"]
        let keyboard = app.keyboards.firstMatch
        let dpad = app.buttons["OK"]
        let input = app.staticTexts["demoPadInputLog"]
        let portraitFrame = app.frame
        for orientation: UIDeviceOrientation in [.portrait, .landscapeRight] {
            device.orientation = orientation
            if orientation.isLandscape { waitForLandscapeIfExpected(portraitFrame) }
            let row = home.frame
            selectMode("keyboard", title: "Keyboard")
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            let sheetOK = app.buttons["liveKeyboardSheetOK"]
            if sheetOK.exists {
                XCTAssertTrue(sheetOK.isHittable)
                XCTAssertLessThanOrEqual(sheetOK.frame.maxY, keyboard.frame.minY)
                assertToolHeader("Close Keyboard")
                app.buttons["closeRemoteTool"].tap()
                XCTAssertTrue(sheetOK.waitForNonExistence(timeout: 5))
                XCTAssertTrue(dpad.isHittable)
                XCTAssertEqual(home.frame.minX, row.minX, accuracy: 2)
                XCTAssertEqual(home.frame.minY, row.minY, accuracy: 2)
                selectMode("standard", title: "D-pad")
                continue
            }
            XCTAssertTrue(dpad.isHittable)
            XCTAssertTrue(app.buttons["Volume up"].isHittable)
            assertNoDraftEditor()
            XCTAssertEqual(home.frame.minX, row.minX, accuracy: 2)
            XCTAssertEqual(home.frame.minY, row.minY, accuracy: 2)
            XCTAssertLessThanOrEqual(dpad.frame.maxY, keyboard.frame.minY)
            let toggle = app.buttons["remoteNativeKeyboardToggle"]
            XCTAssertLessThanOrEqual(app.buttons["Right"].frame.maxX, toggle.frame.minX)
            XCTAssertLessThanOrEqual(toggle.frame.maxY, keyboard.frame.minY)
            XCTAssertLessThanOrEqual(app.buttons["Volume up"].frame.maxY, keyboard.frame.minY)
            if orientation == .portrait {
                keyboard.keys["z"].tap()
                XCTAssertEqual(input.label, "1:z")
            }
            captureKeyboard(orientation.isLandscape ? "iPad landscape native keyboard" : "iPad portrait native keyboard")
            toggle.tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            XCTAssertEqual(home.frame.minY, row.minY, accuracy: 2)
            if orientation == .portrait {
                toggle.tap()
                XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
                let systemHide = keyboard.buttons["Hide keyboard"]
                XCTAssertTrue(systemHide.isHittable)
                systemHide.tap()
                XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
                XCTAssertEqual(toggle.label, "Show keyboard")
            }
            selectMode("standard", title: "D-pad")
        }
    }

    func testIPadNativeKeyboardForwardsLiveInput() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        for orientation: UIDeviceOrientation in [.portrait, .landscapeRight] {
            device.orientation = orientation
            launch(openMode: false, additionalArguments: ["-padMode", "standard"])
            selectMode("keyboard", title: "Keyboard")
            assertLiveKeyboard(capture: orientation.isLandscape ? "iPad landscape live typing" : "iPad portrait live typing")
            app.terminate()
        }
    }

    func testIPadBufferedKeyboardUsesSystemKeyboardAndSendsDraft() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        for orientation: UIDeviceOrientation in [.portrait, .landscapeRight] {
            device.orientation = orientation
            launch(openMode: false, additionalArguments: ["-padMode", "standard", "-demoBufferedKeyboard", "YES"])
            XCTAssertEqual(app.frame.width > app.frame.height, orientation.isLandscape)
            let field = app.textFields["Search or type…"]
            let keyboard = app.keyboards.firstMatch
            let send = app.buttons["Send text"]
            let input = app.staticTexts["demoPadInputLog"]
            let text = "Nature documentaries"
            let homeFrame = app.buttons["Home"].frame
            let previousInput = input.label
            selectMode("keyboard", title: "Keyboard")
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            XCTAssertEqual(app.textFields.matching(identifier: "Search or type…").count, 1)
            XCTAssertEqual(app.buttons.matching(identifier: "Send text").count, 1)
            XCTAssertTrue(app.buttons["OK"].isHittable)
            XCTAssertFalse(send.isEnabled)
            field.typeText(text)
            XCTAssertEqual(field.value as? String, text)
            app.buttons["closeRemoteTool"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))

            XCTAssertTrue(app.buttons["OK"].isHittable)
            XCTAssertEqual(app.buttons["Home"].frame, homeFrame)
            XCTAssertEqual(input.label, previousInput, "Editing and closing the draft must not send text.")
            openTool("Keyboard")
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, text)
            let view = orientation.isLandscape ? "landscape" : "portrait"
            captureKeyboard("iPad buffered system keyboard \(view)")
            send.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            XCTAssertEqual(input.label, "1:\(text)")

            openTool("Keyboard")
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertFalse(send.isEnabled)
            app.buttons["closeRemoteTool"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            app.terminate()
        }
    }

    private func assertNoDraftEditor() {
        // XCTest can report the focused UIKit input receiver even when it is hidden.
        // Only buffered typing should expose a draft or an interactive text field.
        XCTAssertFalse(app.textFields["Search or type…"].exists)
        for field in app.textFields.allElementsBoundByIndex {
            XCTAssertFalse(field.isHittable, field.debugDescription)
        }
    }

    func testNativeKeyboardForwardsLiveInput() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard"])

        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["OK"].isHittable)
        assertNoDraftEditor()
        let input = app.staticTexts["demoPadInputLog"]
        for (index, key) in ["z", "x", "c"].enumerated() {
            keyboard.keys[key].tap()
            XCTAssertEqual(input.label, "\(index + 1):\(key)")
        }
        keyboard.keys.matching(NSPredicate(format: "label ==[c] %@", "Delete")).firstMatch.tap()
        XCTAssertEqual(input.label, "4:Delete")
        keyboard.buttons["Return"].tap()
        XCTAssertEqual(input.label, "5:Enter")
        captureKeyboard("Native iOS keyboard in Remote mode")

        app.buttons["Hide keyboard"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        app.buttons["Show keyboard"].tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        openTool("Watch")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
    }

    func testNativeKeyboardShowsUnpaired() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard", "-demoUnpaired", "YES"])
        XCTAssertTrue(app.buttons["Pair"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["keyboardInput-live"].isEnabled)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.buttons["Pair"].tap()
        XCTAssertTrue(app.textFields["Pairing code"].waitForExistence(timeout: 5))
    }

    func testLandscapeKeyboardKeepsRecoveryAndDraftAvailable() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeRight
        for (flag, title) in [("-demoUnpaired", "Pair"), ("-demoUnreachableTV", "Try again")] {
            launch(openMode: false, additionalArguments: ["-padMode", "keyboard", flag, "YES"])
            let retry = app.buttons[title]
            XCTAssertTrue(retry.wait(for: \.isHittable, toEqual: true, timeout: 5))
            let live = app.buttons["keyboardInput-live"]
            XCTAssertFalse(live.isEnabled)
            let keyboard = app.keyboards.firstMatch
            XCTAssertFalse(keyboard.exists)
            captureKeyboard("offline-" + title)
            app.buttons["keyboardInput-compose"].tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            tapSystemKey("d", on: keyboard)
            let field = app.textFields["Search or type…"]
            let text = field.value as? String
            XCTAssertEqual(text?.lowercased(), "d")
            XCTAssertTrue(retry.isHittable)
            app.buttons["Send text"].tap()
            let message = app.staticTexts["Couldn’t send text. Check your TV connection and try again."]
            XCTAssertTrue(message.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertLessThanOrEqual(message.frame.maxY, keyboard.frame.minY + 1)
            XCTAssertEqual(field.value as? String, text)
            XCTAssertEqual(keyboardLog.label, "0:None")
            captureKeyboard("draft-" + title)
            app.terminate()
        }
    }

    func testLandscapeComposeCanScrollFromFailedSendToRetryAtLargestText() throws {
        try requireStandardIPhone()
        checkLargeTextRecovery(in: .landscapeRight)
    }

    func testFoldedDuoPortraitCanScrollFromFailedSendToRetryAtLargestText() throws {
        try requireDuoPosture("closed")
        checkLargeTextRecovery(in: .portrait)
    }

    private func checkLargeTextRecovery(in orientation: UIDeviceOrientation) {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = orientation
        launch(openMode: false, logInput: false, additionalArguments: [
            "-padMode", "keyboard", "-demoUnreachableTV", "YES",
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue
        ])
        let compose = app.buttons["keyboardInput-compose"]
        XCTAssertTrue(compose.wait(for: \.isHittable, toEqual: true, timeout: 5))
        compose.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        tapSystemKey("d", on: keyboard)
        app.buttons["Send text"].tap()
        let error = app.staticTexts["Couldn’t send text. Check your TV connection and try again."]
        XCTAssertTrue(error.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThanOrEqual(error.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertGreaterThan(error.frame.height, 55)
        captureKeyboard("large-text-send-failure")
        let field = app.textFields["Search or type…"]
        let retry = app.buttons["Try again"]
        let close = app.buttons["closeRemoteTool"]
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = app.frame.width * 0.3
        origin.withOffset(CGVector(dx: x, dy: keyboard.frame.minY * 0.3))
            .press(forDuration: 0.08, thenDragTo: origin.withOffset(CGVector(dx: x, dy: keyboard.frame.minY - 5)))
        XCTAssertTrue(retry.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(close.isHittable)
        if orientation.isPortrait {
            XCTAssertFalse(retry.frame.intersects(close.frame))
        } else {
            XCTAssertGreaterThanOrEqual(retry.frame.minY, close.frame.maxY - 1)
        }
        XCTAssertLessThanOrEqual(retry.frame.maxY, field.frame.minY + 1)
        XCTAssertLessThanOrEqual(retry.frame.maxY, keyboard.frame.minY)
        XCTAssertTrue(keyboard.exists)
        XCTAssertEqual((field.value as? String)?.lowercased(), "d")
        captureKeyboard("large-text-retry")
        retry.tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "d")
    }

    func testLandscapeKeyboardKeepsTVHeaderReachable() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "keyboard", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ])
        let keyboard = app.keyboards.firstMatch
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Living Room LG")).firstMatch
        let power = app.buttons["Turn off TV"]
        let settings = app.buttons["Settings"]
        XCTAssertTrue(keyboard.wait(for: \.isHittable, toEqual: true, timeout: 5))
        if !picker.isHittable {
            openTool("TV Controls")
            XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(settings.isHittable)
            XCTAssertTrue(power.isHittable)
            captureKeyboard("landscape-keyboard-panel")
            app.buttons["Close TV Controls"].tap()
        }
        app.buttons["Hide keyboard"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        guard app.buttons["Mute"].exists else {
            // Very narrow landscape phones keep the single-column keyboard.
            openTool("TV Controls")
            XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
            return
        }
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(settings.isHittable)
        XCTAssertTrue(power.isHittable)
        XCTAssertLessThanOrEqual(power.frame.maxY, app.buttons["Menu"].frame.minY)
        XCTAssertTrue(app.buttons["Mute"].isHittable)
        captureKeyboard("landscape-keyboard-header")
    }

    func testLandscapeNumberPadCanReachTVControls() {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        openTool("Number pad")
        XCTAssertTrue(app.buttons["2"].waitForExistence(timeout: 5))
        // Settings identifies the system toolbar even when the test has no posture override.
        if ProcessInfo.processInfo.environment["OPEN_REMOTE_DUO_POSTURE"] == "closed" ||
            app.toolbars.buttons["Settings"].exists {
            assertDuoVolume()
        } else {
            XCTAssertFalse(app.buttons["Volume up"].exists)
        }
        openTool("TV Controls")
        let volume = app.popovers.buttons["Volume up"]
        XCTAssertTrue(volume.wait(for: \.isHittable, toEqual: true, timeout: 5))
        volume.tap()
        XCTAssertEqual(keyboardLog.label, "1:Volume up")
        captureKeyboard("numbers-controls")
        app.buttons["Close TV Controls"].tap()
        XCTAssertTrue(app.buttons["2"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["OK"].isHittable)
    }

    func testCompactComposeKeepsEditingAndNavigationSeparate() throws {
        try checkLandscapeCompose(accessibilityText: false)
    }

    func testLandscapeComposeWithAccessibilityTextKeepsControlsSeparate() throws {
        try checkLandscapeCompose(accessibilityText: true)
    }

    private func checkLandscapeCompose(accessibilityText: Bool) throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeRight
        var arguments = ["-padMode", "keyboard"]
        if accessibilityText {
            arguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        }
        launch(openMode: false, additionalArguments: arguments)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let compose = app.buttons["keyboardInput-compose"]
        compose.tap()
        let field = app.textFields["Search or type…"]
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        tapSystemKey("a", on: keyboard)
        let controls = ["Left", "Up", "OK", "Down", "Right", "Clear typed text", "Hide keyboard"]
        let picker = app.buttons["keyboardInput-live"].frame.union(compose.frame)
        XCTAssertEqual(app.buttons.matching(identifier: "closeRemoteTool").count, 1)
        captureKeyboard(accessibilityText ? "accessible-compose" : "compact-compose")
        for title in controls {
            let button = app.buttons[title]
            XCTAssertTrue(button.isHittable, title)
            XCTAssertGreaterThanOrEqual(button.frame.width, 43.9, title)
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.9, title)
            XCTAssertFalse(button.frame.intersects(picker), title)
            XCTAssertFalse(button.frame.intersects(field.frame), title)
            XCTAssertLessThanOrEqual(button.frame.maxY, keyboard.frame.minY + 1, title)
        }
        app.buttons["Clear typed text"].tap()
        XCTAssertFalse(app.buttons["Send text"].isEnabled)
        if !app.buttons["Play or pause"].exists {
            openTool("TV Controls")
            XCTAssertTrue(app.buttons["Volume up"].waitForExistence(timeout: 5))
            app.buttons["Close TV Controls"].tap()
        }
    }

    func testNativeKeyboardKeepsNavigationReachableInLandscape() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeRight
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard"])

        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        for label in ["OK", "Clear typed text", "Hide keyboard", "Back", "Home"] {
            let button = app.buttons[label]
            XCTAssertTrue(button.isHittable, "\(label) should be reachable with the keyboard open")
            XCTAssertLessThanOrEqual(button.frame.maxY, keyboard.frame.minY)
        }
    }

    func testLocalizedClearRemainsReachableInLandscape() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeRight

        for (language, label) in [("de", "Eingegebenen Text löschen"), ("ja", "入力した文字を消去")] {
            launch(openMode: false, additionalArguments: ["-padMode", "keyboard", "-AppleLanguages", "(\(language))"])
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            let clear = app.buttons[label]
            XCTAssertTrue(clear.isHittable)
            XCTAssertLessThanOrEqual(clear.frame.maxY, keyboard.frame.minY)
            captureKeyboard("Landscape Clear \(language)")
            app.terminate()
        }
    }

    func testQuickKeyboardRetainsRejectedTextUntilExplicitRetry() throws {
        try requireStandardIPhone()
        launch(openMode: false, additionalArguments: [
            "-padMode", "standard", "-demoConnectionPaused", "YES", "-demoConnectionDelayMS", "1000",
            "-demoBufferedKeyboard", "YES",
        ])
        openTool("Keyboard")
        let field = app.textFields["Search or type…"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let draft = "Nature documentaries"
        field.typeText(draft)
        let send = app.buttons["Send text"]
        send.tap()

        let error = app.staticTexts["Couldn’t send text. Check your TV connection and try again."]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, draft)
        let dismissedOnReconnect = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: field)
        dismissedOnReconnect.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [dismissedOnReconnect], timeout: 2), .completed)
        send.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }

    func testLiveTypingWaitsForAConnectionAndResumesAfterRetry() throws {
        try requireStandardIPhone()
        launch(openMode: false, additionalArguments: [
            "-padMode", "keyboard", "-demoConnectionPaused", "YES", "-demoConnectionDelayMS", "2200",
        ])
        let keyboard = app.keyboards.firstMatch
        let retry = app.buttons["Try again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.exists)
        let clear = app.buttons["Clear typed text"]
        XCTAssertTrue(clear.exists)
        XCTAssertFalse(clear.isEnabled)
        retry.tap()
        XCTAssertFalse(app.buttons["keyboardInput-live"].isEnabled)
        XCTAssertFalse(keyboard.exists)
        XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["keyboardInput-live"].isEnabled)
        XCTAssertTrue(clear.isEnabled)
        tapSystemKey("z", on: keyboard)
        XCTAssertEqual(keyboardLog.label, "1:z")
    }

    func testLeavingLiveTypingDuringRetryDoesNotReopenKeyboard() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: [
            "-padMode", "keyboard", "-demoConnectionPaused", "YES", "-demoConnectionDelayMS", "2200",
        ])
        let retry = app.buttons["Try again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        retry.tap()
        app.buttons["closeRemoteTool"].tap()
        let picker = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Connected")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertEqual(keyboardLog.label, "0:None")
    }

    func testBufferedIPhoneUsesTheSystemKeyboardAndPreservesDraftOnRotation() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard", "-demoBufferedKeyboard", "YES"])
        assertBufferedDraftThroughLayoutChange(changeLayout: {
            device.orientation = .landscapeRight
        }, capture: "iPhone landscape buffered keyboard")
    }

    func testIPadPreservesTheBufferedDraftOnRotation() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard", "-demoBufferedKeyboard", "YES"])
        let portrait = app.frame
        assertBufferedDraftThroughLayoutChange(changeLayout: {
            device.orientation = .landscapeRight
            waitForLandscapeIfExpected(portrait)
        }, capture: "iPad rotated buffered keyboard")
    }

    private func assertBufferedDraftThroughLayoutChange(changeLayout: () -> Void, capture: String) {
        let field = app.textFields["Search or type…"]
        let keyboard = app.keyboards.firstMatch
        let send = app.buttons["Send text"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        field.typeText("Nature documentaries")
        changeLayout()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Nature documentaries")
        if !keyboard.exists { field.tap() }
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        captureKeyboard(capture)
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Home"].isHittable)
        XCTAssertTrue(app.buttons["OK"].isHittable)
        XCTAssertEqual(keyboardLog.label, "0:None")
        openTool("Keyboard")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Nature documentaries")
        send.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(keyboardLog.label, "1:Nature documentaries")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        app.buttons["OK"].tap()
        XCTAssertEqual(keyboardLog.label, "2:OK")
    }

    private func requireStandardIPhone() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Requires an iPhone simulator.")
        let environment = ProcessInfo.processInfo.environment
        // The model identifier also covers Duo runs without a posture fixture.
        try XCTSkipIf(environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" ||
                      environment["OPEN_REMOTE_DUO_POSTURE"] != nil,
                      "Duo uses its posture-specific keyboard tests.")
    }

    private func assertFoldedKeyboardClose(file: StaticString = #filePath, line: UInt = #line) {
        assertToolHeader("Close Keyboard", file: file, line: line)
        let close = app.buttons["closeRemoteTool"].frame
        let home = app.buttons["Home"].frame
        XCTAssertGreaterThan(close.minY, home.maxY, file: file, line: line)
        XCTAssertEqual(close.maxX, home.maxX, accuracy: 1, file: file, line: line)
        for id in ["keyboardInput-live", "keyboardInput-compose", "Clear typed text", "remoteNativeKeyboardToggle"] {
            XCTAssertFalse(close.intersects(app.buttons[id].frame), id, file: file, line: line)
        }
    }

    func testFoldedDuoUsesTheSystemKeyboardInPortraitAndLandscape() throws {
        try requireDuoPosture("closed")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        for orientation: UIDeviceOrientation in [.portrait, .landscapeRight] {
            device.orientation = orientation
            launch(openMode: false, additionalArguments: ["-padMode", "standard"])
            selectMode("keyboard", title: "Keyboard")
            assertFoldedKeyboardClose()
            assertLiveKeyboard(capture: orientation.isLandscape ? "Duo folded landscape" : "Duo folded portrait")
            assertDuoVolume()
            app.terminate()
        }
    }

    func testFoldedDuoComposeKeepsNavigationAndVolumeReachable() throws {
        try requireDuoPosture("closed")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, additionalArguments: ["-demoLGCursor", "YES", "-padMode", "keyboard"])
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        app.buttons["keyboardInput-compose"].tap()
        let field = app.textFields["Search or type…"]
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        tapSystemKey("d", on: keyboard)
        for orientation: UIDeviceOrientation in [.portrait, .landscapeLeft, .landscapeRight] {
            device.orientation = orientation
            XCTAssertTrue(keyboard.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual((field.value as? String)?.lowercased(), "d")
            assertFoldedKeyboardClose()
            assertDuoVolume()
            XCTAssertTrue(toolsMenu.isHittable)
            XCTAssertTrue(app.buttons["Settings"].isHittable)
            XCTAssertTrue(app.buttons["Turn off TV"].isHittable)
            let picker = app.buttons["keyboardInput-live"].frame.union(app.buttons["keyboardInput-compose"].frame)
            for title in ["Left", "Up", "OK", "Down", "Right", "Clear typed text", "Hide keyboard", "Send text"] {
                let button = app.buttons[title]
                XCTAssertTrue(button.isHittable, title)
                let frame = button.frame
                XCTAssertGreaterThanOrEqual(frame.width, 43.9, title)
                XCTAssertGreaterThanOrEqual(frame.height, 43.9, title)
                XCTAssertLessThanOrEqual(frame.maxY, keyboard.frame.minY + 1, title)
                XCTAssertFalse(frame.intersects(picker), title)
                XCTAssertFalse(frame.intersects(field.frame), title)
            }
            captureKeyboard("Folded Compose \(orientation.rawValue)")
        }
        checkTVControlsInMore()
    }

    func testFoldedDuoUsesTheLGPowerOffLabel() throws {
        try requireDuoPosture("closed")
        guard #available(iOS 27.1, *) else { throw XCTSkip("Requires the native Duo toolbar.") }
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, additionalArguments: [
            "-padMode", "standard", "-demoLGCursor", "YES", "-AppleLanguages", "(es)",
        ])
        let power = app.buttons["Apagar el televisor"]
        XCTAssertTrue(power.waitForExistence(timeout: 5))
        XCTAssertTrue(power.isHittable)
        XCTAssertGreaterThan(power.frame.midX, app.frame.midX)
        XCTAssertFalse(app.buttons["Encender o apagar"].exists)
    }

    func testFoldedDuoPreservesTheBufferedDraftOnRotation() throws {
        try requireDuoPosture("closed")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard", "-demoBufferedKeyboard", "YES"])
        assertBufferedDraftThroughLayoutChange(changeLayout: {
            device.orientation = .landscapeRight
        }, capture: "Duo folded buffered keyboard")
    }

    private func assertClearBelowDPad() {
        let clear = app.buttons["Clear typed text"]
        let down = app.buttons["Down"]
        XCTAssertTrue(clear.isHittable)
        XCTAssertEqual(clear.frame.midX, app.buttons["OK"].frame.midX, accuracy: 1)
        XCTAssertLessThan(down.frame.maxY, clear.frame.minY)
    }



    private func captureKeyboard(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testIPadRestoredBufferedKeyboardModeShowsTheSystemKeyboard() throws {
        try requireIPad()
        launch(openMode: false, logInput: false,
               additionalArguments: ["-padMode", "keyboard", "-demoBufferedKeyboard", "YES"])

        let field = app.textFields["Search or type…"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(toolsMenu.isHittable)
        XCTAssertTrue(app.buttons["OK"].isHittable)
        XCTAssertFalse(app.buttons["q"].exists)
    }

    func testIPadLandscapeCursorKeepsSettingsAndVolumeReachable() throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeRight
        launch(openMode: false, logInput: false, sideBySide: true,
               additionalArguments: ["-demoLGCursor", "YES", "-padMode", "cursor"])

        let settings = app.buttons["lgCursorSettings"]
        let touchpad = app.descendants(matching: .any).matching(identifier: "lgCursorTouchpad").firstMatch
        let volume = app.buttons["Volume up"]
        let back = app.buttons["lgCursorBack"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(touchpad.isHittable)
        XCTAssertTrue(back.isHittable)
        XCTAssertGreaterThanOrEqual(back.frame.minY - touchpad.frame.maxY, 11)
        XCTAssertTrue(volume.isHittable)
        XCTAssertFalse(volume.frame.intersects(touchpad.frame))
        XCTAssertGreaterThan(touchpad.frame.height, 240)
        XCTAssertGreaterThan(touchpad.frame.width, app.frame.width * 0.3)
        XCTAssertGreaterThanOrEqual(touchpad.frame.minY - app.buttons["Home"].frame.maxY, 15)
        let strip = app.descendants(matching: .any).matching(identifier: "Scroll strip").firstMatch
        XCTAssertTrue(strip.isHittable)
        XCTAssertEqual(settings.frame.midX, strip.frame.midX, accuracy: 2)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "iPad landscape LG cursor"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        settings.tap()
        let sheet = app.navigationBars["Cursor Settings"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["Cursor speed"].isHittable)
        sheet.buttons["Done"].tap()
        XCTAssertTrue(touchpad.isHittable)
        XCTAssertTrue(volume.isHittable)
    }

    func testIPadLandscapeCursorCanSwapSides() throws {
        try assertIPadLandscapeCursorCanSwapSides()
    }

    func testIPadLandscapeCursorCanSwapSidesWithAccessibilityText() throws {
        try assertIPadLandscapeCursorCanSwapSides(accessibilityText: true)
    }

    private func assertIPadLandscapeCursorCanSwapSides(accessibilityText: Bool = false) throws {
        try requireIPad()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeRight
        var arguments = ["-demoLGCursor", "YES", "-padMode", "cursor"]
        if accessibilityText {
            arguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        }
        launch(openMode: false, logInput: false, sideBySide: !accessibilityText, additionalArguments: arguments)

        let settings = app.buttons["lgCursorSettings"]
        let touchpad = app.descendants(matching: .any).matching(identifier: "lgCursorTouchpad").firstMatch
        let strip = app.descendants(matching: .any).matching(identifier: "Scroll strip").firstMatch
        let swap = app.buttons["ipadCursorSwapSides"]
        let sheet = app.navigationBars["Cursor Settings"]
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        if accessibilityText {
            let backBar = app.buttons["lgCursorBack"]
            XCTAssertTrue(app.buttons["remoteModePicker"].exists)
            XCTAssertTrue(backBar.isHittable)
            XCTAssertGreaterThan(backBar.frame.height, app.buttons["Home"].frame.height * 1.1)
            XCTAssertGreaterThanOrEqual(touchpad.frame.height, 259)
        }
        if accessibilityText {
            checkTVControlsInMore()
        } else {
            XCTAssertTrue(app.buttons["Volume up"].isHittable)
        }
        let stripStartedOnLeft = strip.frame.midX < touchpad.frame.midX
        defer {
            if strip.isHittable && (strip.frame.midX < touchpad.frame.midX) != stripStartedOnLeft {
                settings.tap()
                if swap.waitForExistence(timeout: 5) { swap.tap() }
            }
        }

        settings.tap()
        XCTAssertTrue(swap.waitForExistence(timeout: 5))
        swap.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(strip.isHittable)
        XCTAssertEqual(strip.frame.midX < touchpad.frame.midX, !stripStartedOnLeft)

        app.terminate()
        launch(openMode: false, logInput: false, sideBySide: !accessibilityText, additionalArguments: arguments)
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertEqual(strip.frame.midX < touchpad.frame.midX, !stripStartedOnLeft)
    }

    private func requireIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad simulator.")
    }

    func testBookPlaybackRepeatsWaitForThePreviousRequestAndStopOnRelease() throws {
        try requireDuoPosture("book")
        launch(additionalArguments: ["-demoInteractiveDelayMS", "900"])
        let forward = app.buttons["Fast forward"]
        XCTAssertTrue(forward.waitForExistence(timeout: 5))
        forward.press(forDuration: 1.0)
        XCTAssertEqual(log.label, "2:Fast forward")

        let unexpectedRepeat = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.count > 2
        }, object: nil)
        unexpectedRepeat.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [unexpectedRepeat], timeout: 0.5), .completed)
    }

    func testBookDirectionalHoldUsesCancellableRepeats() throws {
        try requireDuoPosture("book")
        launch(openMode: false, additionalArguments: ["-padMode", "standard", "-demoInteractiveDelayMS", "900"])
        let ok = app.buttons["OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 5))
        let target = ok.coordinate(withNormalizedOffset: CGVector(dx: 1.4, dy: 0.5))
        assertDelayedHoldSendsOneRepeat(log: app.staticTexts["demoPadInputLog"], key: "Right") {
            target.press(forDuration: 1)
        }
    }

    func testHandheldDirectionalHoldWaitsForThePreviousRepeat() {
        launch(openMode: false, additionalArguments: ["-padMode", "standard", "-demoInteractiveDelayMS", "900"])
        let ok = app.buttons["OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 5))
        let target = ok.coordinate(withNormalizedOffset: CGVector(dx: 1.4, dy: 0.5))
        assertDelayedHoldSendsOneRepeat(log: app.staticTexts["demoPadInputLog"], key: "Right") {
            target.press(forDuration: 1)
        }
    }

    func testKeyboardSheetDeleteCanRepeatWhileTheSheetIsOpen() {
        launch(openMode: false, additionalArguments: ["-demoSheet", "keyboard", "-demoInteractiveDelayMS", "900"])
        let delete = app.buttons["Delete on TV"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        let close = app.buttons["closeRemoteTool"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(close.label, "Close Keyboard")
        XCTAssertLessThanOrEqual(close.frame.maxY, delete.frame.minY)
        XCTAssertGreaterThan(close.frame.midX, app.frame.midX)
        captureKeyboard("keyboard-sheet")
        delete.press(forDuration: 1)
        close.tap()

        let padLog = app.staticTexts["demoPadInputLog"]
        XCTAssertTrue(padLog.waitForExistence(timeout: 5))
        XCTAssertEqual(padLog.label, "2:Delete")
    }

    func testPausedBufferedKeyboardCanHoldDeleteUntilTheLocalTextIsGone() {
        launch(openMode: false, additionalArguments: [
            "-padMode", "keyboard", "-demoConnectionPaused", "YES", "-demoBufferedKeyboard", "YES",
        ])
        let field = app.textFields["Search or type…"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let delete = app.buttons["Delete draft character"]
        XCTAssertFalse(delete.isEnabled)
        field.typeText("abc")
        XCTAssertTrue(delete.isEnabled)
        delete.press(forDuration: 1.2)
        XCTAssertFalse(delete.isEnabled)
        XCTAssertFalse(app.buttons["Send text"].isEnabled)
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(keyboardLog.label, "0:None")
    }

    func testTVDeleteIsDisabledOnTheNumberPadAndKeyboardSheetWhilePaused() {
        let paused = ["-demoConnectionPaused", "YES"]
        launch(openMode: false, additionalArguments: paused + ["-padMode", "keypad"])
        let delete = app.buttons.matching(identifier: "Delete").firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertFalse(delete.isEnabled)

        XCTAssertTrue(app.buttons["0"].waitForExistence(timeout: 5))

        app.terminate()
        launch(openMode: false, additionalArguments: paused + ["-demoSheet", "keyboard"])
        let sheetDelete = app.buttons["Delete on TV"]
        XCTAssertTrue(sheetDelete.waitForExistence(timeout: 5))
        XCTAssertFalse(sheetDelete.isEnabled)
    }

    func testBookPlaybackStopsWhenTheTouchLeavesTheButton() throws {
        try requireDuoPosture("book")
        launch()
        let forward = app.buttons["Fast forward"]
        XCTAssertTrue(forward.waitForExistence(timeout: 5))
        let center = forward.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let outside = forward.coordinate(withNormalizedOffset: CGVector(dx: -0.35, dy: 0.5))
        center.press(forDuration: 0.15, thenDragTo: outside, withVelocity: .fast, thenHoldForDuration: 0.7)
        XCTAssertEqual(log.label, "1:Fast forward")
    }

    func testBookDuoUsesTheSystemKeyboardOnEitherRemoteSide() throws {
        try requireDuoPosture("book")
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        selectMode("keyboard", title: "Keyboard")
        assertLiveKeyboard(capture: "Duo Book keyboard")
        let swap = app.buttons["bookSwapSides"]
        let ok = app.buttons["OK"]
        XCTAssertTrue(swap.isHittable)
        let wasOnLeft = ok.frame.midX < swap.frame.midX
        swap.tap()
        defer { if swap.isHittable && (ok.frame.midX < swap.frame.midX) != wasOnLeft { swap.tap() } }
        XCTAssertEqual(ok.frame.midX < swap.frame.midX, !wasOnLeft)
        assertLiveKeyboard(capture: "Duo Book keyboard with main remote swapped", expectedInputCount: 3)
    }

    func testTabletopKeypadMediaHoldUsesCancellableRepeats() throws {
        try requireDuoPosture("tabletop")
        launch(openMode: false, additionalArguments: ["-padMode", "keypad", "-demoInteractiveDelayMS", "900"])
        let forward = app.buttons["Fast forward"]
        XCTAssertTrue(forward.waitForExistence(timeout: 5))
        XCTAssertTrue(forward.isHittable)
        assertDelayedHoldSendsOneRepeat(log: app.staticTexts["demoPadInputLog"], key: "Fast forward") {
            forward.press(forDuration: 1)
        }
    }

    private func assertDelayedHoldSendsOneRepeat(log: XCUIElement, key: String, expectedCount: Int = 2, hold: () -> Void) {
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        hold()
        let expected = "\(expectedCount):\(key)"
        XCTAssertEqual(log.label, expected)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            log.label != expected
        }, object: nil)
        changed.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 0.5), .completed)
    }

    func testTabletopShowsTVStatusAboveTheRemoteAndPlayback() throws {
        try requireDuoPosture("tabletop")
        launch(additionalArguments: ["-demoForegroundAppPackage", "com.google.android.youtube.tv"])
        let tv = app.buttons["tabletopTVSelection"]
        XCTAssertTrue(tv.waitForExistence(timeout: 5))

        XCTAssertTrue(tv.label.contains("Living Room TV"))
        XCTAssertTrue(tv.label.contains("Connected"))
        let reportedApp = app.descendants(matching: .any)["tabletopForegroundApp"].firstMatch
        XCTAssertTrue(reportedApp.isHittable)
        XCTAssertEqual(reportedApp.label, "Last reported app, YouTube")
        let play = app.buttons["Play or pause"]
        let volume = app.buttons["Volume down"]
        XCTAssertTrue(play.isHittable)
        XCTAssertTrue(volume.isHittable)
        XCTAssertGreaterThan(stick.frame.midY, tv.frame.midY)
        XCTAssertLessThan(play.frame.maxY, stick.frame.minY)
        XCTAssertLessThan(volume.frame.maxY, stick.frame.minY)
        XCTAssertGreaterThan(stick.frame.width, app.windows.firstMatch.frame.width * 0.85)
        XCTAssertFalse(tvAppsSheet.exists)
        play.tap()
        XCTAssertEqual(log.label, "1:Play or pause")

        selectMode("keyboard", title: "Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
        XCTAssertTrue(play.isHittable)
        XCTAssertTrue(volume.isHittable)
        play.tap()
    }

    func testTabletopUsesTheSystemKeyboardWithLiveInput() throws {
        try requireDuoPosture("tabletop")
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        selectMode("keyboard", title: "Keyboard")
        assertLiveKeyboard(capture: "Duo Tabletop keyboard")
        XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
        XCTAssertFalse(app.buttons["tabletopKeyboardSheet"].exists)
        XCTAssertTrue(app.buttons["tabletopTVSelection"].isHittable)
        XCTAssertTrue(app.buttons["Play or pause"].isHittable)
        assertTabletopDirectionPadOnRight(minimumGap: 60)
    }

    func testTabletopCanOpenWatchFromLiveTypingOrABufferedDraft() throws {
        try requireDuoPosture("tabletop")
        let device = XCUIDevice.shared
        let original = device.orientation
        addTeardownBlock { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        // On the partially open Duo, this rotates the inner display to portrait.
        device.orientation = .landscapeLeft
        for buffered in [false, true] {
            launch(openMode: false, additionalArguments: [
                "-padMode", "keyboard", "-demoBufferedKeyboard", buffered ? "YES" : "NO",
            ])
            let keyboard = app.keyboards.firstMatch
            let draft = app.textFields["Search or type…"]
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            if buffered {
                draft.typeText("Nature documentaries")
                XCTAssertEqual(keyboardLog.label, "0:None")
            } else {
                tapSystemKey("q", on: keyboard)
                XCTAssertEqual(keyboardLog.label, "1:q")
            }

            openWatchFromTabletopKeyboard()
            let watch = shortcuts[0]
            XCTAssertTrue(watch.isSelected)
            watch.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            if buffered {
                XCTAssertEqual(draft.value as? String, "Nature documentaries")
                XCTAssertEqual(keyboardLog.label, "0:None")
                app.buttons["Send text"].tap()
                XCTAssertEqual(keyboardLog.label, "1:Nature documentaries")
            } else {
                tapSystemKey("x", on: keyboard)
                XCTAssertEqual(keyboardLog.label, "2:x")
            }
            app.terminate()
        }
    }

    func testTabletopWatchKeyboardCommandRestoresBufferedDraft() throws {
        try requireDuoPosture("tabletop")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard", "-demoBufferedKeyboard", "YES"])
        let draft = app.textFields["Search or type…"]
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        draft.typeText("Nature documentaries")
        openWatchFromTabletopKeyboard(usingShortcut: true)
        app.buttons["watchReturnToRemote"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.value as? String, "Nature documentaries")
        XCTAssertEqual(keyboardLog.label, "0:None")
    }

    func testTabletopNavigationKeepsFollowingLiveTextInOrderAfterReconnect() throws {
        try requireDuoPosture("tabletop")
        for title in ["Back", "Home"] {
            launch(openMode: false, additionalArguments: [
                "-padMode", "keyboard", "-demoConnectionPaused", "YES", "-demoConnectionDelayMS", "3200",
                "-demoInputHistory", "YES",
            ])
            let keyboard = app.keyboards.firstMatch
            let picker = app.buttons["tabletopTVSelection"]
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            XCTAssertFalse(keyboard.exists)
            app.buttons["Try again"].tap()
            XCTAssertTrue(picker.label.contains("Connecting"))
            XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
            app.buttons[title].tap()
            tapSystemKey("z", on: keyboard)
            tapSystemKey("x", on: keyboard)

            let dispatched = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "\(title), z, x"), object: keyboardLog)
            XCTAssertEqual(XCTWaiter.wait(for: [dispatched], timeout: 6), .completed)
            XCTAssertEqual(keyboardLog.label, "3:x")
            app.terminate()
        }
    }

    func testTabletopKeyboardShortcutStaysInline() throws {
        try requireDuoPosture("tabletop")
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        openTool("Keyboard")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
        app.buttons["remoteNativeKeyboardToggle"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        app.buttons["remoteNativeKeyboardToggle"].tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
    }

    func testTabletopKeepsRecoveryActionsAboveTheControls() throws {
        try requireDuoPosture("tabletop")
        let tvName = "Upstairs Family Room Television"
        let sizes = [("L", "default text size"), ("AccessibilityM", "Accessibility Medium"),
                     ("AccessibilityXXXL", "largest accessibility text size")]
        for (flag, title) in [("-demoUnpaired", "Pair"), ("-demoUnreachableTV", "Try again")] {
            for (category, size) in sizes {
                var arguments = ["-padMode", "standard", flag, "YES",
                                 "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(category)"]
                if category == "AccessibilityXXXL" {
                    arguments += ["-demoTVName", tvName]
                }
                launch(openMode: false, logInput: false, additionalArguments: arguments)
                let action = app.buttons[title]
                let picker = app.buttons["tabletopTVSelection"]
                XCTAssertTrue(action.waitForExistence(timeout: 5))
                XCTAssertTrue(action.isHittable)
                XCTAssertTrue(picker.isHittable, picker.debugDescription)
                XCTAssertLessThan(action.frame.maxY, app.buttons["Home"].frame.minY)
                if category == "AccessibilityXXXL" {
                    XCTAssertTrue(picker.label.contains(tvName))
                    XCTAssertLessThan(picker.frame.maxY, action.frame.minY)
                } else {
                    XCTAssertLessThan(action.frame.maxY, app.buttons["Menu"].frame.minY)
                }
                captureKeyboard("Duo Tabletop \(title) at \(size)")
                if title == "Pair" {
                    action.tap()
                    XCTAssertTrue(app.textFields["Pairing code"].waitForExistence(timeout: 5))
                }
                app.terminate()
            }
        }
    }

    func testTabletopScalesConnectedTVPickerAndKeepsItVisible() throws {
        try requireDuoPosture("tabletop")
        let sizes = [("L", "default text size"), ("AccessibilityM", "Accessibility Medium"),
                     ("AccessibilityXXXL", "largest accessibility text size")]
        var previousHeight: CGFloat = 0
        for (category, size) in sizes {
            launch(openMode: false, logInput: false, additionalArguments: [
                "-padMode", "standard", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(category)",
            ])
            let picker = app.buttons["tabletopTVSelection"]
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            XCTAssertTrue(picker.isHittable)
            XCTAssertTrue(picker.label.contains("Connected"))
            XCTAssertLessThan(picker.frame.maxY, app.buttons["Home"].frame.minY)
            XCTAssertGreaterThan(picker.frame.height, previousHeight, size)
            previousHeight = picker.frame.height
            captureKeyboard("Duo Tabletop connected picker at \(size)")
            app.terminate()
        }
    }

    func testTabletopKeepsTVPickerVisibleWhileConnecting() throws {
        try requireDuoPosture("tabletop")
        launch(openMode: false, logInput: false, additionalArguments: [
            "-padMode", "standard", "-demoConnectionPaused", "YES", "-demoConnectionDelayMS", "3500",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM",
        ])
        let picker = app.buttons["tabletopTVSelection"]
        let ok = app.buttons["OK"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(picker.isHittable)
        let initialFrame = picker.frame
        XCTAssertTrue(ok.isHittable)
        ok.tap()

        let connecting = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Connecting"), object: picker)
        XCTAssertEqual(XCTWaiter.wait(for: [connecting], timeout: 3), .completed)
        XCTAssertTrue(picker.isHittable)
        XCTAssertEqual(picker.frame.minY, initialFrame.minY, accuracy: 1)
        captureKeyboard("Duo Tabletop connecting picker at Accessibility Medium")

        let connected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Connected"), object: picker)
        XCTAssertEqual(XCTWaiter.wait(for: [connected], timeout: 5), .completed)
        XCTAssertTrue(picker.isHittable)
        XCTAssertEqual(picker.frame.minY, initialFrame.minY, accuracy: 1)
    }

    func testTabletopKeyboardFitsRokuControlsInANarrowPane() throws {
        try requireDuoPosture("tabletop")
        launch(openMode: false, logInput: false, additionalArguments: [
            "-padMode", "keyboard", "-demoRokuPlayer", "YES", "-demoShortTabletopCompanionWidth", "375",
        ])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
        XCTAssertTrue(app.buttons["tabletopTVSelection"].isHittable)
        XCTAssertFalse(app.buttons["Volume up"].exists)
        XCTAssertFalse(app.buttons["TV Tuner"].exists)
        let fastForward = app.buttons["Fast forward"]
        XCTAssertTrue(fastForward.isHittable)
        XCTAssertGreaterThanOrEqual(fastForward.frame.width, 44)
        XCTAssertGreaterThanOrEqual(app.buttons["Left"].frame.minX - fastForward.frame.maxX, 23.5)
        assertClearBelowDPad()
        captureKeyboard("Duo Tabletop Roku keyboard controls at 375 points")
    }

    private let duoCaptureModes = [
        (id: "standard", title: "D-pad", file: "directional-pad"),
        (id: "keypad", title: "Number pad", file: "number-pad"),
        (id: "eyesFree", title: "Joystick", file: "joystick"),
        (id: "cursor", title: "Cursor", file: "cursor"),
        (id: "keyboard", title: "Keyboard", file: "keyboard"),
    ]

    func testTabletopNavigationStaysFixedAcrossModes() throws {
        try requireDuoPosture("tabletop")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoLGCursor", "YES", "-padMode", "standard",
        ])
        let picker = app.buttons["tabletopTVSelection"]
        let back = app.buttons["Back"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(back.isHittable)
        let navigation = navigationBack.frame.union(app.buttons["Home"].frame)
        XCTAssertLessThan(picker.frame.maxY, navigation.minY)
        let ok = app.buttons["OK"]
        XCTAssertTrue(ok.isHittable)
        XCTAssertGreaterThan(ok.frame.width, 77)
        XCTAssertGreaterThan(ok.frame.minY, navigation.maxY)

        for mode in duoCaptureModes {
            if mode.id != "standard" { selectMode(mode.id, title: mode.title) }
            assertDuoCaptureMode(mode.id)
            if mode.id != "keyboard" { assertTabletopNavigationUnchanged(from: navigation) }
            assertTabletopTVControls(navigation: app.buttons["Home"].frame, typing: mode.id == "keyboard")
            captureKeyboard("tabletop-\(mode.file)")
            if mode.id == "keyboard" {
                let keyboard = app.keyboards.firstMatch
                let typingRow = navigationBack.frame.union(app.buttons["Home"].frame)
                XCTAssertLessThanOrEqual(typingRow.maxY, keyboard.frame.minY + 1)
                app.buttons["remoteNativeKeyboardToggle"].tap()
                XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
                assertTabletopNavigationUnchanged(from: typingRow)
            }
        }
        selectMode("standard", title: "D-pad")
        assertTabletopNavigationUnchanged(from: navigation)
    }

    private func assertTabletopTVControls(navigation: CGRect, typing: Bool, file: StaticString = #filePath, line: UInt = #line) {
        for label in ["Menu", "Input", "Info", "Search", "Channel up", "Channel down", "Volume up", "Volume down",
                      "Mute", "Rewind", "Play or pause", "Fast forward"] {
            let buttons = app.buttons.matching(identifier: label)
            XCTAssertEqual(buttons.count, 1, "\(label) should appear once", file: file, line: line)
            let button = buttons.firstMatch
            XCTAssertTrue(button.isHittable, "\(label) should be reachable", file: file, line: line)
            if typing {
                XCTAssertGreaterThan(button.frame.minY, navigation.maxY, file: file, line: line)
            } else {
                XCTAssertLessThan(button.frame.maxY, navigation.minY, file: file, line: line)
            }
        }
    }

    func testCaptureAllFullyOpenPortraitDuoModes() throws {
        try requireDuoPosture("flat-portrait")
        launch(openMode: false, logInput: false, additionalArguments: ["-demoLGCursor", "YES", "-padMode", "standard"])
        XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 5))
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(window.width, 600)
        XCTAssertGreaterThan(window.height, window.width)
        XCTAssertFalse(app.buttons["tabletopTVSelection"].exists)
        for mode in duoCaptureModes {
            if mode.id != "standard" { selectMode(mode.id, title: mode.title) }
            assertDuoCaptureMode(mode.id)
            captureKeyboard("expanded-portrait-\(mode.file)")
        }
    }

    private func assertDuoCaptureMode(_ mode: String) {
        let active: XCUIElement
        switch mode {
        case "standard": active = app.buttons["OK"]
        case "keypad": active = app.buttons["0"]
        case "eyesFree": active = stick
        case "cursor": active = app.descendants(matching: .any)["lgCursorTouchpad"].firstMatch
        default: active = app.keyboards.firstMatch
        }
        XCTAssertTrue(active.waitForExistence(timeout: 5), mode)
        if mode == "keyboard" {
            XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
            XCTAssertTrue(active.keys.matching(NSPredicate(format: "label ==[c] %@", "q")).firstMatch.isHittable)
        } else {
            XCTAssertTrue(active.isHittable, mode)
        }
    }

    func testShortTabletopUsesTheSystemKeyboardWithLiveInput() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: ["-padMode", "standard", "-demoShortTabletop", "YES"])
        let back = app.buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        let navigation = navigationBack.frame.union(app.buttons["Home"].frame)
        selectMode("keyboard", title: "Keyboard")
        assertLiveKeyboard(capture: "Short Tabletop keyboard")
        XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
        assertShortTabletopCompanionFits()
        let typingRow = navigationBack.frame.union(app.buttons["Home"].frame)
        XCTAssertGreaterThanOrEqual(typingRow.height, 44)
        app.buttons["remoteNativeKeyboardToggle"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        assertTabletopNavigationUnchanged(from: typingRow)
        app.buttons["closeRemoteTool"].tap()
        XCTAssertTrue(app.buttons["closeRemoteTool"].waitForNonExistence(timeout: 5))
        assertTabletopNavigationUnchanged(from: navigation)
    }

    func testTabletopKeyboardKeepsOKAndClearInOrderAfterRetry() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait

        for (buttonID, lastCommand) in [("OK", "OK"), ("Clear typed text", "Delete")] {
            launch(openMode: false, additionalArguments: [
                "-padMode", "keyboard", "-demoShortTabletop", "YES",
                "-demoConnectionPaused", "YES", "-demoConnectionDelayMS", "3000",
            ])
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 5))
            XCTAssertFalse(keyboard.exists)
            app.buttons["Try again"].tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
            tapSystemKey("q", on: keyboard)
            let button = app.buttons[buttonID]
            XCTAssertTrue(button.isHittable)
            button.tap()
            let dispatched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "2:\(lastCommand)"),
                                                       object: keyboardLog)
            XCTAssertEqual(XCTWaiter.wait(for: [dispatched], timeout: 5), .completed)
            XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
            app.terminate()
        }
    }

    func testShortTabletopStacksControlsInANarrowWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Requires an iPhone simulator.")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, additionalArguments: [
            "-padMode", "keyboard", "-demoShortTabletop", "YES", "-demoShortTabletopCompanionWidth", "375",
        ])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
        XCTAssertTrue(app.buttons["Volume up"].isHittable)
        XCTAssertTrue(app.buttons["Left"].isHittable)
        XCTAssertLessThan(app.buttons["Play or pause"].frame.maxY, app.buttons["Left"].frame.minY)
        assertShortTabletopCompanionFits(width: 375)
        openWatchFromTabletopKeyboard()
    }

    func testShortTabletopKeepsTheBufferedDraftInlineUntilSend() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: [
            "-padMode", "keyboard", "-demoShortTabletop", "YES", "-demoBufferedKeyboard", "YES",
        ])
        assertInlineTabletopDraft(capture: "Short Tabletop buffered draft")
    }

    func testTabletopKeepsTheBufferedDraftInlineUntilSend() throws {
        try requireDuoPosture("tabletop")
        launch(openMode: false, additionalArguments: ["-padMode", "keyboard", "-demoBufferedKeyboard", "YES"])
        assertInlineTabletopDraft(capture: "Duo Tabletop buffered draft")
    }

    func testTabletopClearsTheFailedSendMessageWhenLeavingKeyboardMode() throws {
        try requireDuoPosture("tabletop")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, additionalArguments: [
            "-padMode", "keyboard", "-demoBufferedKeyboard", "YES", "-demoConnectionPaused", "YES",
            "-demoConnectionDelayMS", "5500",
        ])
        let field = app.textFields["Search or type…"]
        let send = app.buttons["Send text"]
        let error = app.staticTexts["Couldn’t send text. Check your TV connection and try again."]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("A draft")
        send.tap()
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(send.isEnabled)

        selectMode("standard", title: "D-pad")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        selectMode("keyboard", title: "Keyboard")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "A draft")
        XCTAssertTrue(send.isEnabled)
        XCTAssertFalse(error.exists)
        XCTAssertEqual(keyboardLog.label, "0:None")
    }

    func testBufferedTabletopDisablesNavigationDuringReconnectButKeepsClearAvailable() throws {
        try requireDuoPosture("tabletop")
        launch(openMode: false, additionalArguments: [
            "-padMode", "keyboard", "-demoBufferedKeyboard", "YES", "-demoConnectionPaused", "YES",
            "-demoConnectionDelayMS", "5500",
        ])
        let field = app.textFields["Search or type…"]
        let clear = app.buttons["Clear typed text"]
        let send = app.buttons["Send text"]
        let ok = app.buttons["OK"]
        let home = app.buttons["Home"]
        let menu = app.buttons["Menu"]
        let input = app.buttons["Input"]
        let picker = app.buttons["tabletopTVSelection"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("First draft")
        clear.tap()
        XCTAssertFalse(send.isEnabled)
        XCTAssertFalse(picker.label.contains("Connecting"))

        field.typeText("Second draft")
        ok.tap()
        let connecting = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Connecting"), object: picker)
        XCTAssertEqual(XCTWaiter.wait(for: [connecting], timeout: 3), .completed)
        XCTAssertFalse(ok.isEnabled)
        XCTAssertFalse(app.buttons["Right"].isEnabled)
        XCTAssertFalse(home.isEnabled)
        XCTAssertFalse(menu.isEnabled)
        XCTAssertFalse(input.isEnabled)
        XCTAssertTrue(clear.isEnabled)
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        input.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        clear.tap()
        XCTAssertFalse(send.isEnabled)
        XCTAssertEqual(keyboardLog.label, "0:None")

        let connected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Connected"), object: picker)
        XCTAssertEqual(XCTWaiter.wait(for: [connected], timeout: 8), .completed)
        XCTAssertTrue(ok.isEnabled)
        XCTAssertTrue(home.isEnabled)
        XCTAssertTrue(menu.isEnabled)
        XCTAssertTrue(input.isEnabled)
        XCTAssertEqual(keyboardLog.label, "0:None")
        ok.tap()
        XCTAssertEqual(keyboardLog.label, "1:OK")
    }

    private func assertInlineTabletopDraft(capture: String) {
        let field = app.textFields["Search or type…"]
        let keyboard = app.keyboards.firstMatch
        let send = app.buttons["Send text"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(field.isHittable)
        XCTAssertTrue(app.buttons["OK"].isHittable)
        XCTAssertTrue(app.buttons["closeRemoteTool"].isHittable)
        XCTAssertFalse(send.isEnabled)
        field.typeText("Nature documentaries")
        XCTAssertEqual(keyboardLog.label, "0:None")
        captureKeyboard(capture)
        let toggle = app.buttons["remoteNativeKeyboardToggle"]
        toggle.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Nature documentaries")
        toggle.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        send.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(keyboardLog.label, "1:Nature documentaries")
    }

    private var tabletopTypingWatch: XCUIElement {
        shortcuts[0].exists ? shortcuts[0] : app.buttons["tabletopKeyboardWatch"]
    }

    func testNarrowTabletopKeepsOneWatchButtonWhileTyping() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, additionalArguments: [
            "-padMode", "keyboard", "-demoShortTabletop", "YES"
        ])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(shortcuts[0].exists)
        captureKeyboard("tabletop-keyboard-watch")
        openWatchFromTabletopKeyboard()
        app.buttons["watchReturnToRemote"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tabletopKeyboardWatch"].isHittable)
    }

    private func openWatchFromTabletopKeyboard(usingShortcut: Bool = false) {
        let watch = tabletopTypingWatch
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Watch")).count, 1)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(watch.isHittable)
        XCTAssertLessThanOrEqual(watch.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertFalse(watch.frame.intersects(app.buttons["Clear typed text"].frame))
        XCTAssertFalse(watch.frame.intersects(app.buttons["remoteNativeKeyboardToggle"].frame))
        if usingShortcut {
            app.typeKey("2", modifierFlags: .command)
        } else {
            watch.tap()
        }
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["watchReturnToRemote"].label, "Close Watch")
        XCTAssertTrue(app.buttons["watchReturnToRemote"].isHittable)
    }

    func testEnteringTabletopMovesTheOpenDraftInline() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeRight
        launch(openMode: false, additionalArguments: [
            "-padMode", "keyboard", "-demoShortTabletop", "YES", "-demoBufferedKeyboard", "YES",
        ])
        let field = app.textFields["Search or type…"]
        let done = app.buttons["closeRemoteTool"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        field.typeText("Nature")
        device.orientation = .portrait
        XCTAssertTrue(app.buttons["closeRemoteTool"].waitForExistence(timeout: 5))
        XCTAssertTrue(field.isHittable)
        XCTAssertEqual(field.value as? String, "Nature")
        XCTAssertTrue(app.buttons["Send text"].isHittable)
        XCTAssertEqual(keyboardLog.label, "0:None")
    }

    private func assertTabletopNavigationUnchanged(from original: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        let home = app.buttons["Home"]
        XCTAssertTrue(toolsMenu.isHittable, "More is reachable", file: file, line: line)
        XCTAssertTrue(home.isHittable, "Navigation Home is reachable", file: file, line: line)
        let current = navigationBack.frame.union(home.frame)
        XCTAssertEqual(current.minX, original.minX, accuracy: 1, file: file, line: line)
        XCTAssertEqual(current.minY, original.minY, accuracy: 1, file: file, line: line)
        XCTAssertEqual(current.width, original.width, accuracy: 1, file: file, line: line)
        XCTAssertEqual(current.height, original.height, accuracy: 1, file: file, line: line)
    }

    private func assertShortTabletopCompanionFits(width: CGFloat? = nil) {
        let companionWidth = width ?? app.windows.firstMatch.frame.width
        // The full control grid and compact D-pad need 386 points inside the 20-point margins.
        if companionWidth >= 426 {
            assertTabletopDirectionPadOnRight(minimumGap: 23.5)
        } else {
            XCTAssertLessThan(app.buttons["Play or pause"].frame.maxY, app.buttons["Left"].frame.minY)
            assertClearBelowDPad()
        }
    }

    private func assertTabletopDirectionPadOnRight(minimumGap: CGFloat) {
        let volume = app.buttons["Volume up"]
        let play = app.buttons["Play or pause"]
        XCTAssertTrue(volume.isHittable)
        XCTAssertTrue(play.isHittable)
        XCTAssertGreaterThanOrEqual(app.buttons["Left"].frame.minX - volume.frame.maxX, minimumGap)
        XCTAssertLessThan(volume.frame.maxY, play.frame.minY)
        let clear = app.buttons["Clear typed text"]
        if clear.frame.minX > app.buttons["Right"].frame.maxX {
            XCTAssertTrue(clear.isHittable)
            XCTAssertEqual(clear.frame.midY, app.buttons["OK"].frame.midY, accuracy: 1)
        } else {
            assertClearBelowDPad()
        }
    }

    func testTabletopJoystickShowsBackBelowTheTrackpad() throws {
        try requireDuoPosture("tabletop")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(logInput: false)
        assertTabletopBackBar("eyesFreeBack", below: stick)
        captureKeyboard("Duo Tabletop joystick with Back")
    }

    func testShortTabletopKeepsTVControlsWhileBrowsing() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(openMode: false, logInput: false, additionalArguments: [
            "-demoShortTabletop", "YES", "-demoLGCursor", "YES", "-padMode", "standard",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ])
        let mute = app.buttons["Mute"]
        for browser in ["Watch", "TV Apps"] {
            XCTAssertTrue(mute.wait(for: \.isHittable, toEqual: true, timeout: 5))
            openTool(browser)
            XCTAssertTrue(mute.waitForNonExistence(timeout: 5))
            openTool("TV Controls")
            XCTAssertTrue(mute.wait(for: \.isHittable, toEqual: true, timeout: 5))
            captureKeyboard("short-tabletop-" + browser)
            app.buttons["Close TV Controls"].tap()
            let close = app.buttons[browser == "Watch" ? "watchReturnToRemote" : "closeRemoteTool"]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertFalse(mute.exists)
            close.tap()
        }
    }

    func testShortTabletopTrackpadsKeepBottomBack() throws {
        try requireStandardIPhone()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .portrait
        launch(logInput: false, additionalArguments: ["-demoLGCursor", "YES", "-demoShortTabletop", "YES"])
        XCTAssertTrue(toolsMenu.isHittable)
        let navigation = navigationBack.frame.union(app.buttons["Home"].frame)
        XCTAssertLessThan(navigation.maxY, stick.frame.minY)
        assertGestureBack("eyesFreeBack", below: stick)

        selectMode("cursor", title: "Cursor")
        let touchpad = app.descendants(matching: .any)["lgCursorTouchpad"].firstMatch
        XCTAssertTrue(touchpad.waitForExistence(timeout: 5))
        XCTAssertTrue(touchpad.isHittable)
        XCTAssertLessThan(navigation.maxY, touchpad.frame.minY)
        assertGestureBack("lgCursorBack", below: touchpad)
        assertTabletopNavigationUnchanged(from: navigation)
    }

    private func assertTabletopBackBar(_ identifier: String, below trackpad: XCUIElement,
                                       file: StaticString = #filePath, line: UInt = #line) {
        let back = app.buttons[identifier]
        XCTAssertTrue(back.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(back.isHittable, file: file, line: line)
        XCTAssertTrue(toolsMenu.isHittable, file: file, line: line)
        XCTAssertLessThan(toolsMenu.frame.maxY, trackpad.frame.minY, file: file, line: line)
        XCTAssertGreaterThanOrEqual(trackpad.frame.height, 209, file: file, line: line)
        XCTAssertGreaterThanOrEqual(back.frame.minY - trackpad.frame.maxY, 11, file: file, line: line)
    }

    func testTabletopLGCursorLeavesRoomForTheTouchpad() throws {
        try requireDuoPosture("tabletop")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original.isValidInterfaceOrientation ? original : .portrait }
        device.orientation = .landscapeLeft
        launch(openMode: false, logInput: false, additionalArguments: ["-demoLGCursor", "YES", "-padMode", "cursor"])
        let touchpad = app.descendants(matching: .any)["lgCursorTouchpad"].firstMatch
        let settings = app.buttons["lgCursorSettings"]
        let volume = app.buttons["Volume up"]
        XCTAssertTrue(touchpad.waitForExistence(timeout: 5))
        XCTAssertTrue(touchpad.isHittable)
        XCTAssertGreaterThan(touchpad.frame.width, app.windows.firstMatch.frame.width * 0.72)
        XCTAssertTrue(volume.isHittable)
        XCTAssertLessThan(volume.frame.maxY, touchpad.frame.minY)
        assertTabletopBackBar("lgCursorBack", below: touchpad)
        XCTAssertTrue(settings.isHittable)
        let strip = app.descendants(matching: .any).matching(identifier: "Scroll strip").firstMatch
        XCTAssertTrue(strip.isHittable)
        XCTAssertEqual(settings.frame.midX, strip.frame.midX, accuracy: 1)
        XCTAssertLessThan(settings.frame.maxY, strip.frame.minY)
        XCTAssertGreaterThan(strip.frame.minX, touchpad.frame.maxX)
        assertCursorHintInside(touchpad)
        captureKeyboard("Duo Tabletop LG cursor")
        settings.tap()
        XCTAssertTrue(app.navigationBars["Cursor Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Scroll with two fingers or the side strip"].exists)
    }

    private func assertCursorHintInside(_ touchpad: XCUIElement) {
        for line in ["Drag to move · Tap to click", "Scroll with two fingers or the side strip"] {
            let hint = app.staticTexts[line].firstMatch
            XCTAssertTrue(hint.waitForExistence(timeout: 5))
            XCTAssertTrue(touchpad.frame.contains(hint.frame))
        }
    }

    func testTabletopMediaStaysPutWhenTheReportedAppIsMissing() throws {
        try requireDuoPosture("tabletop")
        launch(additionalArguments: ["-demoForegroundAppPackage", "com.google.android.youtube.tv"])
        XCTAssertTrue(app.descendants(matching: .any)["tabletopForegroundApp"].firstMatch.isHittable)
        let volumeWithApp = app.buttons["Volume up"].frame
        let playbackWithApp = app.buttons["Play or pause"].frame
        XCTAssertGreaterThan(volumeWithApp.height, 0)
        XCTAssertGreaterThan(playbackWithApp.height, 0)
        app.terminate()

        launch(additionalArguments: ["-demoForegroundAppPackage", "example.unrecognized"])
        XCTAssertFalse(app.descendants(matching: .any)["tabletopForegroundApp"].firstMatch.exists)
        let volume = app.buttons["Volume up"]
        let playback = app.buttons["Play or pause"]
        XCTAssertTrue(volume.isHittable)
        XCTAssertTrue(playback.isHittable)
        XCTAssertEqual(volume.frame.midY, volumeWithApp.midY, accuracy: 1)
        XCTAssertEqual(playback.frame.midY, playbackWithApp.midY, accuracy: 1)
    }

    func testFoldedVolumeControlsInPortraitAndLandscape() throws {
        try requireDuoPosture("closed")
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        defer {
            if originalOrientation.isValidInterfaceOrientation { device.orientation = originalOrientation }
        }
        for orientation: UIDeviceOrientation in [.portrait, .landscapeRight] {
            device.orientation = orientation
            try assertVolumeControlsInGestureModes(isLandscape: orientation.isLandscape)
        }
    }

    func testFoldedDuoVolumeHoldsWaitForThePreviousRepeatAndStopOnRelease() throws {
        try requireDuoPosture("closed")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { if original.isValidInterfaceOrientation { device.orientation = original } }
        for orientation: UIDeviceOrientation in [.portrait, .landscapeRight] {
            device.orientation = orientation
            launch(openMode: false, additionalArguments: ["-padMode", "standard", "-demoInteractiveDelayMS", "900"])
            XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 5))
            for (label, count) in [("Volume up", 2), ("Volume down", 4)] {
                let button = app.toolbars.buttons[label]
                XCTAssertTrue(button.isHittable)
                assertDelayedHoldSendsOneRepeat(log: keyboardLog, key: label, expectedCount: count) {
                    button.press(forDuration: 1)
                }
            }
            app.terminate()
        }
    }

    func testFoldedDuoVolumeStopsWhenTheTouchLeavesTheButton() throws {
        try requireDuoPosture("closed")
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        let up = app.toolbars.buttons["Volume up"]
        XCTAssertTrue(up.waitForExistence(timeout: 5))
        let center = up.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let outside = up.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.5))
        center.press(forDuration: 0.15, thenDragTo: outside, withVelocity: .fast, thenHoldForDuration: 0.7)
        XCTAssertEqual(keyboardLog.label, "1:Volume up")
    }

    func testFoldedDuoOmitsUnsupportedVolumeButtons() throws {
        try requireDuoPosture("closed")
        launch(additionalArguments: ["-demoRokuPlayer", "YES"])
        XCTAssertTrue(toolsMenu.isHittable)
        XCTAssertFalse(app.buttons["Volume up"].exists)
        XCTAssertFalse(app.buttons["Volume down"].exists)
    }

    func testFoldedDuoKeepsVolumeInToolsAndSheets() throws {
        try requireDuoPosture("closed")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { if original.isValidInterfaceOrientation { device.orientation = original } }
        device.orientation = .portrait
        for mode in ["keyboard", "keypad"] {
            launch(openMode: false, logInput: false, additionalArguments: ["-padMode", mode])
            XCTAssertTrue(app.buttons["closeRemoteTool"].waitForExistence(timeout: 5))
            assertDuoVolume()
            captureKeyboard("Duo volume " + mode)
            app.terminate()
        }
        launch(openMode: false, watch: true)
        XCTAssertTrue(app.buttons["All apps"].waitForExistence(timeout: 5))
        assertDuoVolume()
        captureKeyboard("Duo volume Watch")
        app.buttons["All apps"].tap()
        XCTAssertTrue(app.buttons["Open YouTube"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertDuoVolume()
        captureKeyboard("Duo volume TV Apps")
        app.terminate()

        launch(openMode: false, additionalArguments: ["-demoSheet", "settings"])
        XCTAssertTrue(app.switches["Haptic Feedback"].waitForExistence(timeout: 5))
        assertDuoVolume()
        captureKeyboard("Duo volume Settings")
    }

    func testFoldedDuoTVControlsGridFitsBothOrientations() throws {
        try requireDuoPosture("closed")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { if original.isValidInterfaceOrientation { device.orientation = original } }
        for orientation: UIDeviceOrientation in [.portrait, .landscapeRight] {
            device.orientation = orientation
            launch(openMode: false, logInput: false, sideBySide: orientation.isLandscape,
                   additionalArguments: ["-padMode", "standard"])
            XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 5))
            let window = app.windows.firstMatch.frame
            XCTAssertEqual(window.width > window.height, orientation.isLandscape)
            assertRemoteControlGrid(verticalToolbar: true)
            XCTAssertTrue(app.buttons["Mute"].isHittable)
            XCTAssertLessThanOrEqual(app.buttons["Mute"].frame.maxY, window.maxY)
            captureKeyboard(orientation.isLandscape ? "Duo folded landscape TV controls grid" : "Duo folded portrait TV controls grid")
            app.terminate()
        }
    }

    private func assertDuoVolume(file: StaticString = #filePath, line: UInt = #line) {
        func volumeButton(_ label: String) -> XCUIElement? {
            // A sheet can leave the covered toolbar in the accessibility hierarchy.
            let buttons = app.toolbars.buttons.matching(identifier: label).allElementsBoundByIndex.filter(\.isHittable)
            XCTAssertEqual(buttons.count, 1, label, file: file, line: line)
            return buttons.first
        }
        guard let up = volumeButton("Volume up"), let down = volumeButton("Volume down") else { return }
        XCTAssertFalse(app.staticTexts["VOL"].exists, file: file, line: line)
        XCTAssertEqual(up.frame.midX, down.frame.midX, accuracy: 1, file: file, line: line)
        XCTAssertLessThan(up.frame.midY, down.frame.midY, file: file, line: line)
    }

    private func assertUtilityColumnAlignment() {
        let menu = app.buttons["Menu"]
        let input = app.buttons["Input"]
        let info = app.buttons["Info"]
        let search = app.buttons["Search"]
        XCTAssertTrue(search.isHittable)
        XCTAssertEqual(menu.frame.midX, info.frame.midX, accuracy: 1)
        XCTAssertEqual(input.frame.midX, search.frame.midX, accuracy: 1)
        XCTAssertEqual(menu.frame.midY, input.frame.midY, accuracy: 1)
        XCTAssertEqual(info.frame.midY, search.frame.midY, accuracy: 1)
        for button in [input, search] {
            XCTAssertEqual(button.frame.width, menu.frame.width, accuracy: 1)
            XCTAssertEqual(button.frame.height, menu.frame.height, accuracy: 1)
        }
    }

    private func assertRemoteControlGrid(verticalToolbar: Bool = false) {
        let volumeUp = app.buttons["Volume up"]
        let volumeDown = app.buttons["Volume down"]
        XCTAssertTrue(app.staticTexts["CH"].isHittable)
        if verticalToolbar { assertDuoVolume() }
        else { XCTAssertTrue(app.staticTexts["VOL"].isHittable) }
        assertUtilityColumnAlignment()
        XCTAssertEqual(volumeUp.frame.midX, volumeDown.frame.midX, accuracy: 1)
        XCTAssertLessThan(volumeUp.frame.midY, volumeDown.frame.midY)
        XCTAssertEqual(app.buttons["Fast forward"].frame.midY, app.buttons["Mute"].frame.midY, accuracy: 1)
    }

    func testFlatLandscapeVolumeControlsInGestureModes() throws {
        try requireDuoPosture("flat-landscape")
        try assertVolumeControlsInGestureModes(isLandscape: true)
    }

    func testFlatLandscapeDuoUsesTheSystemKeyboard() throws {
        try requireDuoPosture("flat-landscape")
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        selectMode("keyboard", title: "Keyboard")
        assertLiveKeyboard(capture: "Duo fully open landscape keyboard")
    }

    func testFlatPortraitDuoUsesTheSystemKeyboard() throws {
        try requireDuoPosture("flat-portrait")
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        selectMode("keyboard", title: "Keyboard")
        assertLiveKeyboard(capture: "Duo fully open portrait keyboard")
    }

    func testFlatPortraitDuoReopensTheHiddenKeyboardFromGestureModes() throws {
        try requireDuoPosture("flat-portrait")
        launch(openMode: false, additionalArguments: ["-demoLGCursor", "YES", "-padMode", "standard"])
        selectMode("keyboard", title: "Keyboard")
        let keyboard = app.keyboards.firstMatch
        for (id, title) in [("cursor", "Cursor"), ("eyesFree", "Eyes-free")] {
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            app.buttons["remoteNativeKeyboardToggle"].tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            selectMode(id, title: title)
            selectMode("keyboard", title: "Keyboard")
            assertDuoCaptureMode("keyboard")
        }
    }

    private func assertLiveKeyboard(capture: String, expectedInputCount: Int = 1) {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["Search or type…"].exists)
        let hasSheet = app.buttons["liveKeyboardSheetOK"].exists
        let ok = hasSheet ? app.buttons["liveKeyboardSheetOK"] : app.buttons["OK"]
        captureKeyboard(capture)
        XCTAssertTrue(ok.isHittable, "OK should stay reachable (app \(app.frame), OK \(ok.frame), keyboard \(keyboard.frame))")
        XCTAssertLessThanOrEqual(ok.frame.maxY, keyboard.frame.minY + 1)
        if !hasSheet {
            for identifier in ["Home", "Back", "remoteNativeKeyboardToggle"] {
                let button = app.buttons[identifier]
                XCTAssertTrue(button.isHittable, "\(identifier) should stay reachable")
                XCTAssertLessThanOrEqual(button.frame.maxY, keyboard.frame.minY + 1)
            }
        }
        tapSystemKey("q", on: keyboard)
        if !hasSheet { XCTAssertEqual(keyboardLog.label, "\(expectedInputCount):q") }
        tapSystemKey("Delete", on: keyboard)
        if hasSheet {
            assertToolHeader("Close Keyboard")
            app.buttons["closeRemoteTool"].tap()
            XCTAssertTrue(ok.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Home"].isHittable)
        }
        XCTAssertEqual(keyboardLog.label, "\(expectedInputCount + 1):Delete")
    }

    private func tapSystemKey(_ label: String, on keyboard: XCUIElement) {
        let key = keyboard.keys.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
        XCTAssertTrue(key.exists)
        if key.isHittable {
            key.tap()
            return
        }
        let frame = key.frame
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
        // Duo's system keyboard can render in its own window outside the app's AX hit-test region.
        let origin = app.frame.origin
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y))
            .tap()
    }

    private func assertVolumeControlsInGestureModes(isLandscape: Bool) throws {
        launch(sideBySide: isLandscape)
        try assertVolumeControls(inputLog: log, isLandscape: isLandscape)
        app.terminate()

        launch(openMode: false, sideBySide: isLandscape,
               additionalArguments: ["-demoLGCursor", "YES", "-padMode", "cursor"])
        XCTAssertTrue(app.descendants(matching: .any)["lgCursorTouchpad"].firstMatch.waitForExistence(timeout: 5))
        try assertVolumeControls(inputLog: app.staticTexts["demoPadInputLog"], isLandscape: isLandscape)
        app.terminate()
    }

    private func assertVolumeControls(inputLog: XCUIElement, isLandscape: Bool) throws {
        let expectedLayout = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = self.app.windows.firstMatch.frame
            return !frame.isEmpty && (isLandscape ? frame.width > frame.height : frame.height > frame.width)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectedLayout], timeout: 5), .completed)
        let increase = app.buttons["Volume up"]
        let decrease = app.buttons["Volume down"]
        let windowFrame = app.windows.firstMatch.frame
        let volumeGroup = increase.frame.union(decrease.frame)
        if app.buttons["Mute"].exists {
            assertRemoteControlGrid(verticalToolbar: true)
            XCTAssertTrue(increase.isHittable)
            XCTAssertTrue(decrease.isHittable)
            XCTAssertLessThanOrEqual(volumeGroup.maxY, windowFrame.maxY)
        } else {
            XCTAssertGreaterThan(volumeGroup.midY, windowFrame.minY + windowFrame.height * 2 / 3)
            for button in [increase, decrease] {
                XCTAssertTrue(button.isHittable)
                let capture = button.screenshot().image
                let bounds = try XCTUnwrap(coloredBounds(in: capture) { red, green, blue in
                    green > 120 && Int(green) - Int(red) > 32 && Int(green) - Int(blue) > 18
                }, "Missing visible volume glyph on \(button.label)")
                let aspect = bounds.width * capture.size.width / (bounds.height * capture.size.height)
                // The speaker extends the plus horizontally and adds height to the minus.
                XCTAssertTrue((1.25...2.8).contains(aspect), "Expected a speaker glyph on \(button.label); aspect was \(aspect)")
            }
        }
        increase.tap()
        XCTAssertEqual(inputLog.label, "1:Volume up")
        decrease.tap()
        XCTAssertEqual(inputLog.label, "2:Volume down")
    }

    func testFlatLandscapeEnlargesTheDirectionalPad() throws {
        try requireDuoPosture("flat-landscape")
        launch(openMode: false, additionalArguments: ["-padMode", "standard"])
        let ok = app.buttons["OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 5))
        // The old 340-point pad cap limited OK to 136 points.
        XCTAssertGreaterThanOrEqual(ok.frame.width, 140)
        XCTAssertTrue(ok.isHittable)
    }

    private func requireDuoPosture(_ posture: String) throws {
        guard ProcessInfo.processInfo.environment["OPEN_REMOTE_DUO_POSTURE"] == posture else {
            throw XCTSkip("Select the Duo posture and set TEST_RUNNER_OPEN_REMOTE_DUO_POSTURE=\(posture) in xcodebuild's environment.")
        }
    }

    func testTVAppsStaysOpenWhenPairingIsRequired() {
        launch(additionalArguments: ["-demoUnpaired", "YES"])
        openTool("TV Apps")
        let youtube = app.buttons["Open YouTube"]
        XCTAssertTrue(youtube.waitForExistence(timeout: 5))
        youtube.tap()
        XCTAssertTrue(app.staticTexts["Pair with your TV to open apps."].waitForExistence(timeout: 5))
        XCTAssertTrue(youtube.exists)
        XCTAssertTrue(app.staticTexts["TV Apps"].exists)
    }

    func testAndroidDemoPowerHasNoSeparateShutdownAction() {
        launch()
        let power = app.buttons["Power"]
        XCTAssertTrue(power.isHittable)
        power.tap()
        XCTAssertEqual(log.label, "1:Power")
        power.press(forDuration: 1.1)
        XCTAssertEqual(log.label, "2:Power")
    }

    func testPowerHoldSendsFullShutdownWithoutAShortPress() {
        launch(additionalArguments: ["-demoSamsung", "YES"])
        let power = app.buttons["Power"]
        XCTAssertTrue(power.isHittable)
        power.tap()
        XCTAssertEqual(log.label, "1:Power")
        power.press(forDuration: 1.1)
        XCTAssertEqual(log.label, "2:Turn off")
    }

    func testMovingDuringPowerHoldSendsNoCommand() {
        launch(additionalArguments: ["-demoSamsung", "YES"])
        let power = app.buttons["Power"]
        XCTAssertTrue(power.isHittable)
        let center = power.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let moved = center.withOffset(CGVector(dx: 15, dy: 0))
        center.press(forDuration: 0.1, thenDragTo: moved, withVelocity: .default, thenHoldForDuration: 0.8)
        XCTAssertEqual(log.label, "0:None")
        power.tap()
        XCTAssertEqual(log.label, "1:Power")
    }

    func testPairingKeepsTheCodeAndCancelReachableAfterRotation() {
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        defer {
            if originalOrientation.isValidInterfaceOrientation { device.orientation = originalOrientation }
        }
        device.orientation = .portrait
        launch(openMode: false, additionalArguments: ["-demoUnpaired", "YES"])
        let startingFrame = app.frame
        app.buttons["Pair"].tap()

        let field = app.textFields["Pairing code"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("AB12C")

        device.orientation = .landscapeRight
        waitForLandscapeIfExpected(startingFrame)
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(cancel.isHittable)
        XCTAssertEqual(field.value as? String, "AB12C")
        field.typeText("0")

        let error = app.staticTexts["Incorrect pairing code."]
        let visibleError = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in error.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visibleError], timeout: 5), .completed)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(app.buttons["Pair"].waitForExistence(timeout: 5))
    }

    func testDownloadedTVArtworkFitsItsGridCell() throws {
        try assertArtworkFitsTiles(size: CGSize(width: 80, height: 125))
        app.terminate()
        try assertArtworkFitsTiles(size: CGSize(width: 175, height: 42))
    }

    private func assertArtworkFitsTiles(size: CGSize) throws {
        let artwork = UIGraphicsImageRenderer(size: size).pngData { context in
            let rect = CGRect(origin: .zero, size: size)
            UIColor.blue.setFill()
            context.fill(rect)
            UIColor.systemYellow.setFill()
            context.fill(rect.insetBy(dx: size.width * 0.25, dy: size.height * 0.16))
        }
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-jellyfin.enabled", "NO", "-page", "0", "-demoSheet", "apps",
                               "-demoAppArtworkURL", "data:image/png;base64,\(artwork.base64EncodedString())"]
        app.launch()

        let first = app.buttons["Open Artwork 1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["suggestedAppsNotice"].exists)
        let tiles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Open Artwork ")).allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(tiles.count, 3)
        XCTAssertEqual(first.frame.height, 72, accuracy: 1)
        for (index, tile) in tiles.enumerated() {
            for neighbor in tiles.dropFirst(index + 1) {
                XCTAssertFalse(tile.frame.intersects(neighbor.frame))
            }
        }
        let artworkLoaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.blueArtworkBounds(in: first.screenshot().image) != nil
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [artworkLoaded], timeout: 5), .completed)
        for tile in tiles {
            let artwork = try XCTUnwrap(blueArtworkBounds(in: tile.screenshot().image), "Missing artwork in \(tile.label)")
            let frame = tile.frame
            let points = artwork.applying(CGAffineTransform(scaleX: frame.width, y: frame.height))
            let expectedScale = min((frame.width - 16) / size.width, (frame.height - 16) / size.height)
            XCTAssertEqual(points.width, size.width * expectedScale, accuracy: 2)
            XCTAssertEqual(points.height, size.height * expectedScale, accuracy: 2)
            XCTAssertEqual(points.midX, frame.width / 2, accuracy: 2)
            XCTAssertEqual(points.midY, frame.height / 2, accuracy: 2)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "TV Apps with downloaded artwork \(Int(size.width))×\(Int(size.height))"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func blueArtworkBounds(in capture: UIImage) -> CGRect? {
        coloredBounds(in: capture) { $0 < 70 && $1 < 100 && $2 > 180 }
    }

    /// Returns the bounds of matching pixels as fractions of the captured image.
    private func coloredBounds(in capture: UIImage, matching: (UInt8, UInt8, UInt8) -> Bool) -> CGRect? {
        // Draw through UIImage so orientation metadata is applied before measuring pixels.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let oriented = UIGraphicsImageRenderer(size: capture.size, format: format)
            .image { _ in capture.draw(at: .zero) }
        guard let image = oriented.cgImage, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = image.width
        let height = image.height
        let stride = width * 4
        var pixels = [UInt8](repeating: 0, count: stride * height)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: stride,
                                          space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            var minX = width
            var minY = height
            var maxX = -1
            var maxY = -1
            for y in 0..<height {
                for x in 0..<width {
                    let offset = y * stride + x * 4
                    guard matching(bytes[offset], bytes[offset + 1], bytes[offset + 2]) else { continue }
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
            guard maxX >= minX, maxY >= minY else { return nil }
            return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
                .applying(CGAffineTransform(scaleX: 1 / CGFloat(width), y: 1 / CGFloat(height)))
        }
    }

    func testRotatingKeepsTheRemoteUsable() {
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        defer {
            if originalOrientation.isValidInterfaceOrientation { device.orientation = originalOrientation }
        }
        device.orientation = .portrait
        launch()
        let startingFrame = app.frame
        device.orientation = .landscapeRight
        waitForLandscapeIfExpected(startingFrame)
        XCTAssertTrue(toolsMenu.isHittable)
        let home = app.buttons["Home"]
        let stick = self.stick
        let layoutReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            home.isHittable && stick.isHittable && home.frame.midY < stick.frame.midY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [layoutReady], timeout: 5), .completed)
        stick.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(log.label, "1:OK")

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Eyes-free remote after rotation"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func waitForLandscapeIfExpected(_ startingFrame: CGRect) {
        // The Duo's inner display can keep a tall app window after a physical rotation.
        guard UIDevice.current.userInterfaceIdiom == .pad ||
              (startingFrame.width < 500 && startingFrame.width < startingFrame.height) else { return }
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.frame.width > self.app.frame.height
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
    }

    private func selectMode(_ id: String, title: String) {
        if (id == "keyboard" || id == "keypad") && app.buttons["closeRemoteTool"].exists {
            app.buttons["closeRemoteTool"].tap()
        }
        if id == "keyboard" || id == "keypad" {
            openTool(title)
            return
        }
        let inline = app.buttons["remoteMode-" + id]
        let picker = app.buttons["remoteModePicker"]
        let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            inline.exists || picker.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 10), .completed)
        if inline.exists {
            inline.tap()
        } else {
            picker.tap()
            app.buttons[title].tap()
        }
    }

    func testTapBackAndHome() {
        launch()
        stick.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
        XCTAssertEqual(log.label, "1:OK")
        app.buttons["eyesFreeBack"].tap()
        XCTAssertEqual(log.label, "2:Back")
        navigationBack.tap()
        XCTAssertEqual(log.label, "3:Back")
        app.buttons["Home"].tap()
        XCTAssertEqual(log.label, "4:Home")
    }

    func testRestingThumbDoesNothing() {
        launch()
        stick.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 0.65)
        XCTAssertEqual(log.label, "0:None")
    }

    func testFloatingStickRepeatsAndStopsOnLift() {
        launch()
        let start = stick.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
        let end = start.withOffset(CGVector(dx: 70, dy: 0))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.9)
        XCTAssertTrue(log.label.hasSuffix(":Right"))
        let afterLift = count
        XCTAssertGreaterThanOrEqual(afterLift, 2)
        let noMore = NSPredicate { [weak self] _, _ in self?.count != afterLift }
        let expectation = XCTNSPredicateExpectation(predicate: noMore, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 0.6), .timedOut)
        XCTAssertTrue(log.label.hasSuffix(":Right"))
    }

    func testDraggingDoesNotSelect() {
        launch()
        let start = stick.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.6))
        let end = start.withOffset(CGVector(dx: 0, dy: -65))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(log.label.hasSuffix(":Up"))
        XCTAssertGreaterThanOrEqual(count, 1)
    }
}
