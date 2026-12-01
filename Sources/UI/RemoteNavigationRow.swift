import SwiftUI

struct RemoteNavigationPress: Equatable {
    let key: RemoteKey
    private let id = UUID()
}

struct RemoteNavigationRow: View {
    static let baseHeight: CGFloat = 54
    @Environment(\.remoteControlScale) private var controlScale
    @Binding var selection: RemoteControlMode
    var modes: [RemoteControlMode]
    let enabled: Bool
    let back: () -> Void
    let home: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            navigationButton("Back", symbol: "arrow.uturn.backward", action: back)
            RemoteModePicker(selection: $selection, modes: modes)
            navigationButton("Home", symbol: "house.fill", action: home)
        }
        .frame(height: Self.baseHeight * controlScale)
    }

    private func navigationButton(_ title: LocalizedStringResource, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19 * controlScale, weight: .semibold))
                .foregroundStyle(Theme.label)
                .frame(width: 48 * controlScale, height: Self.baseHeight * controlScale)
                .background(KeySurface(shape: RoundedRectangle(cornerRadius: 18)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(title))
    }
}

private struct RemoteModePicker: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.remoteControlScale) private var controlScale
    @Binding var selection: RemoteControlMode
    let modes: [RemoteControlMode]

    var body: some View {
        GeometryReader { geo in
            if !dynamicTypeSize.isAccessibilitySize && geo.size.width >= CGFloat(modes.count) * 44 + 10 {
                HStack(spacing: 0) {
                    ForEach(modes) { mode in
                        Button {
                            select(mode)
                        } label: {
                            Image(systemName: mode.symbol)
                                .font(.system(size: 17 * controlScale, weight: .semibold))
                                .foregroundStyle(selection == mode ? Color.black : Theme.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Capsule().fill(selection == mode ? Theme.accent : .clear))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(mode.title)
                        .accessibilityIdentifier("remoteMode-" + mode.rawValue)
                        .accessibilityAddTraits(selection == mode ? .isSelected : [])
                    }
                }
                .padding(5)
            } else {
                Menu {
                    Picker("Control mode", selection: Binding(get: { selection }, set: select)) {
                        ForEach(modes) { mode in Label(mode.title, systemImage: mode.symbol).tag(mode) }
                    }
                } label: {
                    Label(selection.title, systemImage: selection.symbol)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Capsule())
                }
                .menuIndicator(.visible)
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .accessibilityLabel("Control mode, \(selection.title)")
                .accessibilityIdentifier("remoteModePicker")
            }
        }
        .background(Capsule().fill(Theme.well))
        .overlay(Capsule().strokeBorder(.white.opacity(0.05), lineWidth: 1))
    }

    private func select(_ mode: RemoteControlMode) {
        guard selection != mode else { return }
        selection = mode
        Haptics.selection()
    }
}

/// A separate Back action only when it can leave a usable touch surface.
struct TrackpadWithBackBar<Surface: View>: View {
    @Environment(\.remoteControlScale) private var controlScale
    @ScaledMetric(relativeTo: .title2) private var baseLabelSize: CGFloat = 22
    var reservedWidth: CGFloat = 0
    let enabled: Bool
    let identifier: String
    let back: () -> Void
    @ViewBuilder let surface: () -> Surface

    var body: some View {
        GeometryReader { viewport in
            let labelSize = baseLabelSize * controlScale
            let barHeight = max(56, baseLabelSize + 34) * controlScale
            let spacing: CGFloat = 12
            VStack(spacing: spacing) {
                surface()
                if viewport.size.width - reservedWidth >= 320 && viewport.size.height >= 260 + spacing + barHeight {
                    TrackpadBackButton(height: barHeight, labelSize: labelSize, enabled: enabled,
                                       identifier: identifier, back: back)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: 24).fill(Theme.keyTop))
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
