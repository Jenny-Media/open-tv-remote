import Foundation

/// Budget for all three navigation styles even on TVs without Cursor.
/// Shortcuts appear in a fixed order as the remote pane grows.
struct RemoteShortcutLayout {
    enum Shortcut: String, CaseIterable {
        case watch, keyboard, apps, numbers
    }

    private static let captionWidth: CGFloat = 76
    let actionWidth: CGFloat
    let spacing: CGFloat
    let capsuleInset: CGFloat
    let shortcuts: [Shortcut]
    let itemWidth: CGFloat

    init(width: CGFloat, scale: CGFloat, modeCount: Int = 3, hasTools: Bool = true,
         accessibilitySize: Bool = false) {
        let actions: CGFloat = hasTools ? 3 : 2
        let count = CGFloat(max(1, modeCount))
        let narrow = width < actions * (48 * scale + 8) + count * 44 + 10
        actionWidth = narrow ? 44 : 48 * scale
        spacing = narrow ? 4 : 8
        capsuleInset = narrow ? 2 : 5
        let available = width - 2 * (actionWidth + spacing + capsuleInset)

        // Keep the shortcut breakpoints independent of the number of supported modes.
        let preferred = Self.captionWidth * scale
        let extra = max(0, available - (actionWidth + spacing) - 3 * preferred)
        let capacity = !hasTools || accessibilitySize ? 0 : Int(extra / (preferred + spacing))
        shortcuts = Array(Shortcut.allCases.prefix(capacity))

        // Only Back and Home sit outside the capsule. At accessibility sizes the
        // text picker needs the remaining space beside a compact More button.
        let slots = count + CGFloat(shortcuts.count) + (hasTools ? 1 : 0)
        itemWidth = accessibilitySize ? actionWidth : max(44, available / slots)
    }

    func showsCaptions(scale: CGFloat, modeTitles: [String], shortcutTitles: [String], menuTitle: String?,
                       fits: (String, CGFloat) -> Bool) -> Bool {
        // Keep reserved titles in the decision so opening a tool never shifts the other icons.
        itemWidth + 0.5 >= Self.captionWidth * scale &&
            modeTitles.allSatisfy { fits($0, itemWidth) } &&
            shortcutTitles.allSatisfy { fits($0, itemWidth) } &&
            (menuTitle.map { fits($0, itemWidth) } ?? true)
    }
}

struct RemoteWindowLayout: Equatable {
    enum Arrangement: Equatable {
        case compact
        case book
        case tabletop
    }

    let controls: CGRect
    let companion: CGRect?
    let arrangement: Arrangement
    let isFlat: Bool
    let hasWideFlatSurface: Bool

    var usesTrailingShortcuts: Bool {
        arrangement != .book && controls.width >= 440 && controls.height < 440 && controls.width > controls.height
    }

    /// Use the window before the keyboard or the page switcher consumes vertical space.
    var fitsSideBySideRemote: Bool {
        // Two 280-point columns fit the mode selector and the four-column TV grid.
        isFlat && controls.width >= 560 && controls.height >= 270 && controls.width > controls.height
    }

    static let keyboardRowWidth: CGFloat = 7 * 44 + 6 * 4

    /// Measure the usable area above the keyboard. The split layout needs one
    /// 44-point row each for navigation, directions, input style and the draft.
    var fitsLandscapeKeyboardColumn: Bool {
        let columnWidth = (controls.width - 1) / 2 - 2 * 8
        let minimumHeight: CGFloat = 4 * 44 + 4 + 6 + 6 + 2 * 2
        return columnWidth >= Self.keyboardRowWidth && controls.height >= minimumHeight
    }

    var fitsTabletControlPanels: Bool {
        hasWideFlatSurface && controls.width >= 760
    }

    init(size: CGSize, division: CGRect?, occlusions: [CGRect] = [], bookRemoteOnRight: Bool = false) {
        let window = CGRect(origin: .zero, size: size)
        let fold = division?.intersection(window)
        let horizontalFold = division.map { $0.width > $0.height } ?? false
        let spacing: CGFloat = 12
        let remote: CGRect
        let extra: CGRect?
        let arrangement: Arrangement
        if let fold, !fold.isNull, horizontalFold,
           fold.minY >= 120, window.maxY - fold.maxY >= 120 {
            remote = CGRect(x: 0, y: fold.maxY + spacing / 2,
                            width: size.width, height: size.height - fold.maxY - spacing / 2)
            extra = CGRect(x: 0, y: 0, width: size.width, height: fold.minY - spacing / 2)
            arrangement = .tabletop
        } else if let fold, !fold.isNull, !horizontalFold,
                  fold.minX >= 210, window.maxX - fold.maxX >= 210 {
            let left = CGRect(x: 0, y: 0, width: fold.minX - spacing / 2, height: size.height)
            let right = CGRect(x: fold.maxX + spacing / 2, y: 0,
                               width: size.width - fold.maxX - spacing / 2, height: size.height)
            remote = bookRemoteOnRight ? right : left
            extra = bookRemoteOnRight ? left : right
            arrangement = .book
        } else if let fold, !fold.isNull {
            // A narrow Split View can include only one usable side of the fold.
            if horizontalFold {
                let topHeight = fold.minY
                let bottomHeight = size.height - fold.maxY
                remote = bottomHeight >= topHeight
                    ? CGRect(x: 0, y: fold.maxY, width: size.width, height: bottomHeight)
                    : CGRect(x: 0, y: 0, width: size.width, height: topHeight)
            } else {
                let leadingWidth = fold.minX
                let trailingWidth = size.width - fold.maxX
                remote = leadingWidth >= trailingWidth
                    ? CGRect(x: 0, y: 0, width: leadingWidth, height: size.height)
                    : CGRect(x: fold.maxX, y: 0, width: trailingWidth, height: size.height)
            }
            extra = nil
            arrangement = .compact
        } else {
            remote = window
            extra = nil
            arrangement = .compact
        }

        controls = Self.avoiding(occlusions, in: remote)
        companion = extra.map { Self.avoiding(occlusions, in: $0) }
        self.arrangement = arrangement
        isFlat = division == nil
        hasWideFlatSurface = isFlat && controls.width >= 640 && controls.height >= 440 &&
            controls.width > controls.height
    }

    /// Reserved camera regions can appear while the window keeps the same size.
    /// Leave the largest unobstructed rectangle for each pane.
    private static func avoiding(_ occlusions: [CGRect], in initial: CGRect) -> CGRect {
        occlusions.reduce(initial) { area, occlusion in
            let covered = area.intersection(occlusion)
            guard !covered.isNull, !covered.isEmpty else { return area }
            let candidates = [
                CGRect(x: area.minX, y: area.minY, width: covered.minX - area.minX, height: area.height),
                CGRect(x: covered.maxX, y: area.minY, width: area.maxX - covered.maxX, height: area.height),
                CGRect(x: area.minX, y: area.minY, width: area.width, height: covered.minY - area.minY),
                CGRect(x: area.minX, y: covered.maxY, width: area.width, height: area.maxY - covered.maxY),
            ]
            return candidates.max { $0.width * $0.height < $1.width * $1.height } ?? area
        }
    }
}
