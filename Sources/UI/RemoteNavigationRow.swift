import SwiftUI
#if os(iOS)
import UIKit

private extension EnvironmentValues {
    @Entry var remoteBarCaptions: RemoteBarCaptions? = nil
}

private struct RemoteBarCaptions {
    let scale: CGFloat
    private var inset: CGFloat { 10 * scale }
    private let minimumScale: CGFloat = 0.78
    private var size: CGFloat { 12 * scale }

    func fits(_ title: String, in width: CGFloat) -> Bool {
        let font = UIFont.systemFont(ofSize: size * minimumScale, weight: .semibold)
        return ceil((title as NSString).size(withAttributes: [.font: font]).width) <= width - 2 * inset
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

struct RemoteBarLabel: View {
    enum Highlight { case none, navigation, tool }

    @Environment(\.remoteControlScale) private var scale
    #if os(iOS)
    @Environment(\.remoteBarCaptions) private var captions
    #endif
    let symbol: String
    let title: String
    var highlight: Highlight = .none

    private var foreground: Color {
        switch highlight {
        case .none: Theme.secondary
        case .navigation: .black
        case .tool: Theme.accent
        }
    }

    private var backgroundColor: Color {
        switch highlight {
        case .none: .clear
        case .navigation: Theme.accent
        case .tool: Theme.accent.opacity(0.14)
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 17 * scale, weight: .semibold))
                .frame(height: 20 * scale)
            #if os(iOS)
            if let captions { captions.label(title) }
            #endif
        }
        .foregroundStyle(foreground)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Capsule().fill(backgroundColor))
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
            let layout = RemoteShortcutLayout(width: bounds.size.width, scale: controlScale,
                                              modeCount: styles.count, hasTools: tools != nil,
                                              accessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let captions = RemoteBarCaptions(scale: controlScale)
            let labeled = !compact && !dynamicTypeSize.isAccessibilitySize &&
                layout.showsCaptions(modeTitles: styles.map(\.styleTitle),
                                     shortcutTitles: layout.shortcuts.map(\.title),
                                     menuTitle: tools == nil ? nil : RemoteToolsMenu.title, fits: captions.fits)
            row(styles: styles, layout: layout)
                .environment(\.remoteBarCaptions, labeled ? captions : nil)
        }
        .frame(height: height)
        #else
        HStack(spacing: 8) {
            navigationButton("Back", symbol: "arrow.uturn.backward", width: 48 * controlScale, action: back)
            RemoteModePicker(selection: $selection, modes: modes)
                .remoteBarWell()
            navigationButton("Home", symbol: "house.fill", width: 48 * controlScale, action: home)
        }
        .frame(height: height)
        #endif
    }

    #if os(iOS)
    private func row(styles: [RemoteControlMode], layout: RemoteShortcutLayout) -> some View {
        HStack(spacing: layout.spacing) {
            navigationButton("Back", symbol: "arrow.uturn.backward", width: layout.actionWidth, action: back)
                .accessibilityIdentifier("remoteNavigationBack")
            HStack(spacing: 0) {
                RemoteModePicker(selection: $selection, modes: styles, showsSelection: showsSelection,
                                 horizontalInset: 0)
                if let tools {
                    ForEach(layout.shortcuts, id: \.self) { shortcut in
                        RemoteToolShortcut(shortcut: shortcut, actions: tools)
                            .frame(width: layout.itemWidth, height: height)
                    }
                    RemoteToolsMenu(actions: tools, watchInRow: layout.shortcuts.contains(.watch))
                        .frame(width: layout.itemWidth, height: height)
                }
            }
            .padding(.horizontal, layout.capsuleInset)
            .remoteBarWell()
            navigationButton("Home", symbol: "house.fill", width: layout.actionWidth, action: home)
        }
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
    @Binding var selection: RemoteControlMode
    let modes: [RemoteControlMode]
    var showsSelection = true
    var horizontalInset: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            let available = geo.size.width - 2 * horizontalInset
            if !dynamicTypeSize.isAccessibilitySize && available >= CGFloat(modes.count) * 44 {
                HStack(spacing: 0) {
                    ForEach(modes) { mode in
                        let selected = showsSelection && selection == mode
                        Button {
                            select(mode)
                        } label: {
                            RemoteBarLabel(symbol: mode.symbol, title: mode.styleTitle,
                                           highlight: selected ? .navigation : .none)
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
