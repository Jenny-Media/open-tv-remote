import SwiftUI
#if os(iOS)
import UIKit

/// Decide for the entire group so all buttons keep the same icon baseline.
struct RemoteBarCaptions {
    let scale: CGFloat
    private var inset: CGFloat { 10 * scale }
    private let minimumScale: CGFloat = 0.78
    private var size: CGFloat { 12 * scale }

    func fit(_ titles: [String], in width: CGFloat) -> Bool {
        let font = UIFont.systemFont(ofSize: size * minimumScale, weight: .semibold)
        return titles.allSatisfy { title in
            ceil((title as NSString).size(withAttributes: [.font: font]).width) <= width - 2 * inset
        }
    }

    func label(_ title: String) -> some View {
        Text(title)
            .font(.system(size: size, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(minimumScale)
            .padding(.horizontal, inset)
            .frame(height: 15 * scale)
    }
}
#endif

struct RemoteBarLabel<Caption: View>: View {
    @Environment(\.remoteControlScale) private var scale
    let symbol: String
    var selected = false
    @ViewBuilder let caption: () -> Caption

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 17 * scale, weight: .semibold))
                .frame(height: 20 * scale)
            caption()
        }
        .foregroundStyle(selected ? Color.black : Theme.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Capsule().fill(selected ? Theme.accent : .clear))
        .padding(.vertical, 5)
    }
}

private extension View {
    func remoteBarWell() -> some View {
        background(Capsule().fill(Theme.well))
            .overlay(Capsule().strokeBorder(.white.opacity(0.05), lineWidth: 1))
    }
}

struct RemoteNavigationPress: Equatable {
    let key: RemoteKey
    private let id = UUID()
}

struct RemoteNavigationRow: View {
    static let baseHeight: CGFloat = 54
    @Environment(\.remoteControlScale) private var controlScale
    #if os(iOS)
    @Environment(\.remoteTools) private var tools
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif
    @Binding var selection: RemoteControlMode
    var modes: [RemoteControlMode]
    let enabled: Bool
    let back: () -> Void
    let home: () -> Void
    var showsSelection = true
    var compact = false
    private var height: CGFloat { (compact ? 44 : Self.baseHeight) * controlScale }

    var body: some View {
        #if os(iOS)
        let styles = modes.filter { !$0.isTool }
        GeometryReader { bounds in
            // Three 44-point actions, three 44-point modes, gaps and insets fit a 280-point pane.
            let actionCount: CGFloat = tools == nil ? 2 : 3
            let regularWidth = actionCount * (48 * controlScale + RemoteShortcutLayout.spacing)
                + CGFloat(styles.count) * 44 + 2 * RemoteShortcutLayout.pickerInset
            let narrow = bounds.size.width < regularWidth
            row(styles: styles, narrow: narrow, width: bounds.size.width)
        }
        .frame(height: height)
        #else
        row(styles: modes, narrow: false)
            .frame(height: height)
        #endif
    }

    private func row(styles: [RemoteControlMode], narrow: Bool, width: CGFloat = 0) -> some View {
        let actionWidth: CGFloat = narrow ? 44 : 48 * controlScale
        return HStack(spacing: narrow ? 4 : RemoteShortcutLayout.spacing) {
            #if os(iOS)
            navigationButton("Back", symbol: "arrow.uturn.backward", width: actionWidth, action: back)
                .accessibilityIdentifier("remoteNavigationBack")
            RemoteModePicker(selection: $selection, modes: styles, showsSelection: showsSelection,
                             horizontalInset: narrow ? 2 : RemoteShortcutLayout.pickerInset)
            if let tools {
                let layout = RemoteShortcutLayout(width: width, scale: controlScale,
                                                  accessibilitySize: dynamicTypeSize.isAccessibilitySize)
                if !layout.shortcuts.isEmpty {
                    shortcutGroup(layout, tools: tools)
                }
                RemoteToolsMenu(actions: tools).frame(width: actionWidth, height: height)
            }
            #else
            navigationButton("Back", symbol: "arrow.uturn.backward", width: actionWidth, action: back)
            RemoteModePicker(selection: $selection, modes: styles)
            #endif
            navigationButton("Home", symbol: "house.fill", width: actionWidth, action: home)
        }
    }

    #if os(iOS)
    private func shortcutGroup(_ layout: RemoteShortcutLayout, tools: RemoteToolActions) -> some View {
        let captions = RemoteBarCaptions(scale: controlScale)
        let showLabels = !compact && captions.fit(layout.shortcuts.map(\.title), in: layout.itemWidth)
        let visible = layout.shortcuts.filter { $0 == .watch ? !tools.hasWatchShortcut : !tools.showsToolStrip }
        let gap = RemoteShortcutLayout.spacing
        // Watch occupies the first slot and the tool strip owns the trailing slots.
        // Keep their space reserved, but only draw the capsule around visible actions.
        let width = CGFloat(layout.shortcuts.count) * (layout.itemWidth + gap) - gap
        return HStack(spacing: gap) {
            ForEach(visible, id: \.self) { shortcut in
                RemoteToolShortcut(shortcut: shortcut, actions: tools, captions: showLabels ? captions : nil)
                    .frame(width: layout.itemWidth, height: height)
            }
        }
        .remoteBarWell()
        .frame(width: width, height: height, alignment: tools.hasWatchShortcut ? .trailing : .leading)
    }
    #endif

    private func navigationButton(_ title: LocalizedStringResource, symbol: String, width: CGFloat,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19 * controlScale, weight: .semibold))
                .foregroundStyle(Theme.label)
                .frame(width: width, height: height)
                .background(KeySurface(shape: RoundedRectangle(cornerRadius: 18)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(title))
    }
}

private extension RemoteControlMode {
    var styleTitle: String {
        #if os(iOS)
        switch self {
        case .standard: return String(localized: "D-pad")
        case .eyesFree: return String(localized: "Joystick")
        default: break
        }
        #endif
        return title
    }
}

private struct RemoteModePicker: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.remoteControlScale) private var controlScale
    @Binding var selection: RemoteControlMode
    let modes: [RemoteControlMode]
    var showsSelection = true
    var horizontalInset: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            let available = geo.size.width - 2 * horizontalInset
            if !dynamicTypeSize.isAccessibilitySize && available >= CGFloat(modes.count) * 44 {
                #if os(iOS)
                // A capsule narrows at the label baseline. Switch the whole row together.
                // SwiftUI rounds the measured frame to the screen's pixel grid.
                let captions = RemoteBarCaptions(scale: controlScale)
                let showsLabels = geo.size.height + 0.5 >= RemoteNavigationRow.baseHeight * controlScale &&
                    available + 0.5 >= CGFloat(modes.count) * RemoteShortcutLayout.modeWidth * controlScale &&
                    captions.fit(modes.map(\.styleTitle), in: available / CGFloat(modes.count))
                #endif
                HStack(spacing: 0) {
                    ForEach(modes) { mode in
                        let selected = showsSelection && selection == mode
                        Button {
                            select(mode)
                        } label: {
                            RemoteBarLabel(symbol: mode.symbol, selected: selected) {
                                #if os(iOS)
                                if showsLabels { captions.label(mode.styleTitle) }
                                #endif
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(mode.styleTitle)
                        .accessibilityIdentifier("remoteMode-" + mode.rawValue)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, horizontalInset)
            } else {
                Menu {
                    Picker("Control mode", selection: Binding(get: { selection }, set: select)) {
                        ForEach(modes) { mode in Label(mode.styleTitle, systemImage: mode.symbol).tag(mode) }
                    }
                } label: {
                    Label(showsSelection ? selection.styleTitle : String(localized: "Control mode"),
                          systemImage: showsSelection ? selection.symbol : "switch.2")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Capsule())
                }
                .menuIndicator(.visible)
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .accessibilityLabel(showsSelection ? Text("Control mode, \(selection.styleTitle)") : Text("Control mode"))
                .accessibilityIdentifier("remoteModePicker")
            }
        }
        .remoteBarWell()
    }

    private func select(_ mode: RemoteControlMode) {
        #if os(macOS)
        guard selection != mode else { return }
        #endif
        selection = mode
        Haptics.selection()
    }
}

/// Reserve the bottom edge first, even when the trackpad is narrow or sits below a hinge.
struct TrackpadWithBackBar<Surface: View>: View {
    @Environment(\.remoteControlScale) private var controlScale
    @ScaledMetric(relativeTo: .title2) private var baseLabelSize: CGFloat = 22
    let enabled: Bool
    let identifier: String
    let back: () -> Void
    @ViewBuilder let surface: () -> Surface

    var body: some View {
        GeometryReader { viewport in
            let height = viewport.size.height
            let gap: CGFloat = height < 200 ? 6 : 12
            let preferred = max(80, (baseLabelSize + 34) * controlScale)
            let barHeight = max(44, min(preferred, height * 0.25))
            VStack(spacing: gap) {
                surface()
                    .frame(height: max(0, height - barHeight - gap))
                TrackpadBackButton(height: barHeight, labelSize: min(baseLabelSize * controlScale, barHeight * 0.5),
                                   enabled: enabled, identifier: identifier, back: back)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

struct TrackpadBackButton: View {
    let height: CGFloat
    var labelSize: CGFloat = 22
    let enabled: Bool
    let identifier: String
    let back: () -> Void

    var body: some View {
        Button(action: back) {
            Label("Back", systemImage: "arrow.uturn.backward")
                .font(.system(size: labelSize, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: 24).fill(Theme.keyTop))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
    }
}

/// The navigation row keeps one position while only the input area changes or scrolls.
struct RemoteModeLayout<Navigation: View, Controls: View>: View {
    private let navigation: Navigation
    private let controls: Controls
    private let spacing: CGFloat

    init(spacing: CGFloat = 12, @ViewBuilder navigation: () -> Navigation, @ViewBuilder controls: () -> Controls) {
        self.spacing = spacing
        self.navigation = navigation()
        self.controls = controls()
    }

    var body: some View {
        VStack(spacing: spacing) {
            navigation
            controls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
