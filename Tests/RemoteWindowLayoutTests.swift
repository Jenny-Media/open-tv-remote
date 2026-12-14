import Foundation
import Testing
@testable import JoystickCore

@Suite("Adaptive remote window geometry")
struct RemoteWindowLayoutTests {
    @Test func shortcutsUseOnlySpaceBeyondTheNavigationControls() {
        let priority: [RemoteShortcutLayout.Shortcut] = [.watch, .keyboard, .apps, .numbers]
        for scale: CGFloat in [1, 1.15, 1.32] {
            var previous = 0
            for width in stride(from: CGFloat(270), through: 1400, by: 1) {
                let row = RemoteShortcutLayout(width: width, scale: scale)
                let count = row.shortcuts.count
                #expect(row.shortcuts == Array(priority.prefix(count)))
                #expect(count == previous || count == previous + 1)
                previous = count
                if count > 0 {
                    #expect(row.itemWidth >= 76 * scale - 0.01)
                    let used = 3 * (48 * scale + 8) + 10 + 3 * 76 * scale + CGFloat(count) * (row.itemWidth + 8)
                    #expect(used <= width + 0.01)
                }
            }
            #expect(previous == 4)
        }
    }

    @Test func shortcutCapacityFollowsPaneWidthAndTextSize() {
        #expect(RemoteShortcutLayout(width: 430, scale: 1).shortcuts.isEmpty)
        #expect(RemoteShortcutLayout(width: 500, scale: 1).shortcuts == [.watch])
        #expect(RemoteShortcutLayout(width: 600, scale: 1).shortcuts == [.watch, .keyboard])
        #expect(RemoteShortcutLayout(width: 690, scale: 1).shortcuts == [.watch, .keyboard, .apps])
        #expect(RemoteShortcutLayout(width: 820, scale: 1).shortcuts.count == 4)
        #expect(RemoteShortcutLayout(width: 680, scale: 1.32).shortcuts == [.watch])
        #expect(RemoteShortcutLayout(width: 1200, scale: 1.32, accessibilitySize: true).shortcuts.isEmpty)
    }

    @Test func oneLongTitleHidesCaptionsAcrossTheWholeBar() {
        let layout = RemoteShortcutLayout(width: 820, scale: 1)
        let modes = ["D-pad", "Joystick", "Cursor"]
        let tools = ["Watch", "Keyboard", "TV Apps", "Number pad"]
        func labeled(overflow: String?) -> Bool {
            layout.showsCaptions(scale: 1, modeTitles: modes, shortcutTitles: tools, menuTitle: "More") {
                title, width in
                let required: CGFloat = title == overflow ? 120 : 40
                return required <= width
            }
        }
        #expect(labeled(overflow: nil))
        for title in modes + tools + ["More"] {
            #expect(!labeled(overflow: title))
        }
    }

    @Test func captionWidthsFollowTheActualButtonSlots() {
        // A 721-point iPad window with eight points of padding on each side.
        let layout = RemoteShortcutLayout(width: 705, scale: 1)
        #expect(layout.shortcuts == [.watch, .keyboard, .apps])
        #expect(layout.modeItemWidth == 76)
        #expect(layout.itemWidth > layout.modeItemWidth)
        #expect(layout.actionWidth == 48)
        let phone = RemoteShortcutLayout(width: 370, scale: 1)
        #expect(!phone.showsCaptions(scale: 1, modeTitles: ["D-pad", "Joystick", "Cursor"],
                                    shortcutTitles: [], menuTitle: "More") { _, _ in true })
        let twoModes = RemoteShortcutLayout(width: 370, scale: 1, modeCount: 2)
        #expect(twoModes.modeItemWidth == 96)
        #expect(twoModes.showsCaptions(scale: 1, modeTitles: ["D-pad", "Joystick"],
                                      shortcutTitles: [], menuTitle: "More") { _, _ in true })
    }

    @Test func compactWindowKeepsAllSpaceForTheRemote() {
        let size = CGSize(width: 374, height: 820)
        let layout = RemoteWindowLayout(size: size, division: nil)

        #expect(layout.arrangement == .compact)
        #expect(layout.controls == CGRect(origin: .zero, size: size))
        #expect(layout.companion == nil)
        #expect(!layout.usesTrailingShortcuts)
    }

    @Test func fullyOpenWindowKeepsTheRemoteAsTheOnlyPane() {
        let size = CGSize(width: 840, height: 590)
        let layout = RemoteWindowLayout(size: size, division: nil)

        #expect(layout.arrangement == .compact)
        #expect(layout.controls == CGRect(origin: .zero, size: size))
        #expect(layout.companion == nil)
        #expect(layout.hasWideFlatSurface)
        #expect(!layout.usesTrailingShortcuts)
    }

    @Test func shortLandscapeWindowMakesRoomForTrailingShortcuts() {
        let size = CGSize(width: 680, height: 360)
        let layout = RemoteWindowLayout(size: size, division: nil)

        #expect(layout.controls == CGRect(origin: .zero, size: size))
        #expect(layout.companion == nil)
        #expect(layout.usesTrailingShortcuts)
        #expect(!layout.hasWideFlatSurface)
    }

    @Test func sideBySideRemoteRequiresTwoUsableColumnsOnOneFlatDisplay() {
        func fits(_ width: CGFloat, _ height: CGFloat, division: CGRect? = nil) -> Bool {
            RemoteWindowLayout(size: CGSize(width: width, height: height), division: division).fitsSideBySideRemote
        }
        #expect(fits(560, 270))
        #expect(fits(1194, 834))
        #expect(!fits(834, 1194))
        #expect(!fits(559, 390))
        #expect(!fits(700, 269))
        #expect(!fits(920, 500, division: CGRect(x: 800, y: 0, width: 40, height: 500)))
    }

    @Test func aShortOrNarrowKeyboardNeedsTheFullLandscapeWidth() {
        func fits(_ width: CGFloat, _ visibleHeight: CGFloat) -> Bool {
            let size = CGSize(width: width, height: visibleHeight)
            return RemoteWindowLayout(size: size, division: nil).fitsLandscapeKeyboardColumn
        }
        #expect(!fits(667, 151))
        #expect(!fits(667, 220))
        #expect(!fits(956, 180))
        #expect(fits(956, 216))
    }

    @Test func tabletPanelsRequireRoomForBothControlGroups() {
        let wide = RemoteWindowLayout(size: CGSize(width: 760, height: 640), division: nil)
        let narrow = RemoteWindowLayout(size: CGSize(width: 759, height: 640), division: nil)
        let short = RemoteWindowLayout(size: CGSize(width: 900, height: 439), division: nil)
        let portrait = RemoteWindowLayout(size: CGSize(width: 834, height: 1194), division: nil)

        #expect(wide.fitsTabletControlPanels)
        #expect(!narrow.fitsTabletControlPanels)
        #expect(!short.fitsTabletControlPanels)
        #expect(!portrait.fitsTabletControlPanels)
    }

    @Test func bookKeepsRemoteAndShortcutsOnEitherSideOfTheFold() throws {
        let fold = CGRect(x: 315, y: 0, width: 42, height: 760)
        let layout = RemoteWindowLayout(size: CGSize(width: 720, height: 760), division: fold)

        #expect(layout.arrangement == .book)
        #expect(layout.controls.maxX < fold.minX)
        #expect((try #require(layout.companion)).minX > fold.maxX)
        #expect(!layout.usesTrailingShortcuts)
        #expect(!layout.hasWideFlatSurface)
    }

    @Test func swappingBookSidesPreservesTheCameraExclusion() throws {
        let size = CGSize(width: 720, height: 700)
        let fold = CGRect(x: 340, y: 0, width: 40, height: size.height)
        let camera = CGRect(x: 635, y: 0, width: 65, height: 44)
        let left = RemoteWindowLayout(size: size, division: fold, occlusions: [camera])
        let right = RemoteWindowLayout(size: size, division: fold, occlusions: [camera], bookRemoteOnRight: true)

        #expect(right.controls == (try #require(left.companion)))
        #expect(right.companion == left.controls)
        #expect(!right.controls.intersects(camera))
    }

    @Test func tabletopKeepsTheControlsOnTheNearHalf() throws {
        let fold = CGRect(x: 0, y: 325, width: 740, height: 34)
        let layout = RemoteWindowLayout(size: CGSize(width: 740, height: 680), division: fold, bookRemoteOnRight: true)

        #expect(layout.arrangement == .tabletop)
        #expect(layout.controls.minY > fold.maxY)
        #expect((try #require(layout.companion)).maxY < fold.minY)
    }

    @Test func compactSplitViewDoesNotCoverTheFold() {
        let fold = CGRect(x: 290, y: 0, width: 30, height: 650)
        let layout = RemoteWindowLayout(size: CGSize(width: 335, height: 650), division: fold)

        #expect(layout.arrangement == .compact)
        #expect(layout.companion == nil)
        #expect(layout.controls.maxX <= fold.minX)
    }

    @Test func cameraExclusionResizesOnlyItsPane() throws {
        let size = CGSize(width: 720, height: 700)
        let camera = CGRect(x: 635, y: 0, width: 65, height: 44)
        let fold = CGRect(x: 340, y: 0, width: 40, height: size.height)
        let clear = RemoteWindowLayout(size: size, division: fold)
        let withCamera = RemoteWindowLayout(size: size, division: fold, occlusions: [camera])

        #expect(withCamera.controls == clear.controls)
        #expect(!(try #require(withCamera.companion)).intersects(camera))
    }
}
