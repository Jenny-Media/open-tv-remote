#if os(iOS)
import SwiftUI

/// Switch input behavior without changing the remote's navigation style or startup tool.
struct KeyboardInputPicker: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        HStack(spacing: 0) {
            choice(.live, title: "Live Typing", shortTitle: "Live")
            choice(.compose, title: "Compose & Send", shortTitle: "Compose")
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: 380)
        .background(Capsule().fill(Theme.well))
    }

    private func choice(_ mode: KeyboardInputMode, title: LocalizedStringResource,
                        shortTitle: LocalizedStringResource) -> some View {
        let selected = model.keyboardInputMode == mode
        return Button {
            guard !selected else { return }
            Haptics.selection()
            model.selectKeyboardMode(mode)
        } label: {
            Text(compact ? shortTitle : title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(compact ? 0.55 : 0.7)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(Capsule().fill(selected ? Color.white.opacity(0.14) : .clear))
                .foregroundStyle(selected ? Theme.accent : Theme.label)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .disabled(mode == .live && !model.canSendKeyboardPadText)
        .opacity(mode == .live && !model.canSendKeyboardPadText ? 0.45 : 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("keyboardInput-" + mode.rawValue)
    }
}

struct RemoteToolActions {
    let keyboard: () -> Void
    var numbers: () -> Void
    var apps: () -> Void
    var watch: () -> Void
    var fullWidth: Binding<Bool>?
    var sidePanelOnLeft = false
    var activeTool: (shortcut: RemoteShortcutLayout.Shortcut, close: () -> Void)?
    var offersTVControls = false
    var showPanelHeader = false
    var usesSystemToolbar = false
}

extension EnvironmentValues {
    @Entry var remoteTools: RemoteToolActions? = nil
}

struct RemoteSidePanelButton: View {
    @Binding var fullWidth: Bool
    let panelOnLeft: Bool
    var inline = false

    var body: some View {
        Button {
            Haptics.tap()
            fullWidth.toggle()
        } label: {
            if inline {
                label
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            } else { label }
        }
    }

    private var label: some View {
        Label {
            if fullWidth { Text("Show Side Panel") }
            else { Text("Hide Side Panel") }
        } icon: {
            Image(systemName: panelOnLeft ? "sidebar.left" : "sidebar.right")
        }
    }
}

extension RemoteShortcutLayout.Shortcut {
    var title: String {
        switch self {
        case .watch: String(localized: "Watch")
        case .keyboard: String(localized: "Keyboard")
        case .apps: String(localized: "TV Apps")
        case .numbers: String(localized: "Number pad")
        }
    }
}

struct RemoteToolShortcut: View {
    @Environment(AppModel.self) private var model
    let shortcut: RemoteShortcutLayout.Shortcut
    let actions: RemoteToolActions
    private var isActive: Bool { actions.activeTool?.shortcut == shortcut }

    var body: some View {
        switch shortcut {
        case .watch:
            button(symbol: "play.rectangle.on.rectangle", action: actions.watch)
                .keyboardShortcut(isActive ? nil : KeyboardShortcut("2", modifiers: .command))
        case .keyboard:
            button(symbol: "keyboard", action: actions.keyboard)
        case .apps:
            button(symbol: "square.grid.2x2", action: actions.apps)
                .disabled(model.current == nil && !isActive)
        case .numbers:
            button(symbol: "123.rectangle", action: actions.numbers)
        }
    }

    private func button(symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            if let tool = actions.activeTool, tool.shortcut == shortcut { tool.close() }
            else { action() }
        } label: {
            RemoteBarLabel(symbol: symbol, title: shortcut.title, highlight: isActive ? .tool : .none)
                .symbolVariant(.fill)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(shortcut.title)
        .accessibilityIdentifier("remoteShortcut-" + shortcut.rawValue)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

struct RemoteToolsMenu: View {
    static var title: String { String(localized: "More") }
    @Environment(AppModel.self) private var model
    let actions: RemoteToolActions
    let watchInRow: Bool
    @State private var showingControls = false

    var body: some View {
        Menu {
            if let fullWidth = actions.fullWidth {
                RemoteSidePanelButton(fullWidth: fullWidth, panelOnLeft: actions.sidePanelOnLeft)
                if fullWidth.wrappedValue {
                    Button("TV Controls", systemImage: "av.remote.fill") { showingControls = true }
                }
                Divider()
            } else if actions.offersTVControls {
                Button("TV Controls", systemImage: "av.remote.fill") { showingControls = true }
                Divider()
            }
            Button("Keyboard", systemImage: "keyboard", action: actions.keyboard)
            Button("Number pad", systemImage: "123.rectangle", action: actions.numbers)
            if model.current != nil {
                Button("TV Apps", systemImage: "square.grid.2x2", action: actions.apps)
            }
            Divider()
            Button("Watch", systemImage: "play.rectangle.on.rectangle", action: actions.watch)
                .keyboardShortcut(watchInRow ? nil : KeyboardShortcut("2", modifiers: .command))
        } label: {
            RemoteBarLabel(symbol: "ellipsis", title: Self.title)
                .contentShape(Rectangle())
        }
        // Keep the same top-to-bottom order even when the menu opens by the hinge.
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(Self.title)
        .accessibilityInputLabels([Text(Self.title), Text("Quick tools")])
        .accessibilityIdentifier("remoteToolsMenu")
        .popover(isPresented: $showingControls) {
            TVControlsPanel(showsHeader: actions.showPanelHeader, usesSystemToolbar: actions.usesSystemToolbar)
                .frame(idealWidth: 340, idealHeight: actions.showPanelHeader ? 330 : 290)
                .environment(\.remoteControlScale, 1)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// The same hit targets are used in the tool pane and on nested Watch pages.
struct ToolHeaderButton: View {
    let symbol: String
    let title: LocalizedStringResource
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.label)
                .frame(width: 44, height: 44)
                .background(KeySurface(shape: Circle()))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}

struct BrowserWidthButton: View {
    @Binding var expanded: Bool
    let expandTitle: LocalizedStringResource
    let collapseTitle: LocalizedStringResource

    var body: some View {
        ToolHeaderButton(symbol: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         title: expanded ? collapseTitle : expandTitle) {
            expanded.toggle()
        }
    }
}

struct RemoteToolHeader: View {
    let title: LocalizedStringResource
    let closeTitle: LocalizedStringResource
    var tvName: String?
    var expansion: Binding<Bool>?
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: tvName == nil ? 24 : 20, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.65)
                    .accessibilityAddTraits(.isHeader)
                if let tvName {
                    Text(tvName).font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if let expansion {
                BrowserWidthButton(expanded: expansion, expandTitle: "Expand TV Apps",
                                   collapseTitle: "Show TV Apps side by side")
                    .accessibilityIdentifier("appsToggleWidth")
            }
            ToolHeaderButton(symbol: "xmark", title: closeTitle, action: close)
                .accessibilityIdentifier("closeRemoteTool")
        }
        .frame(height: 44)
    }
}

/// Standalone sheets cover the mode bar, so they keep direct switching and Done.
struct RemoteQuickTools: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var scale
    var showingApps = false
    let keyboard: () -> Void
    let numbers: () -> Void
    let apps: () -> Void
    let done: () -> Void

    private var activeMode: RemoteControlMode? {
        !showingApps && model.remoteControlMode.isTool ? model.remoteControlMode : nil
    }

    var body: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                tools(showsLabels: true)
                tools(showsLabels: false)
            }
            Button(action: done) { doneLabel }
                .accessibilityIdentifier("closeRemoteTool")
        }
        .frame(maxWidth: 480)
        .padding(.vertical, 2)
    }

    private var doneLabel: some View {
        Text("Done")
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minWidth: 52, minHeight: 46 * scale)
            .contentShape(Rectangle())
            .layoutPriority(1)
    }

    private func tools(showsLabels: Bool) -> some View {
        HStack(spacing: 8) {
            tool("Keyboard", symbol: "keyboard", selected: activeMode == .keyboard, showsLabels: showsLabels, action: keyboard)
                .accessibilityIdentifier(showingApps ? "appsKeyboardShortcut" : "remoteKeyboardShortcut")
            tool("Number pad", symbol: nil, selected: activeMode == .keypad, showsLabels: showsLabels, action: numbers)
                .accessibilityIdentifier(showingApps ? "appsNumberShortcut" : "remoteMode-keypad")
            if model.current != nil {
                tool("TV Apps", symbol: "square.grid.2x2.fill", selected: showingApps, showsLabels: showsLabels, action: apps)
                    .accessibilityIdentifier("remoteAppsShortcut")
            }
        }
    }

    private func tool(_ title: LocalizedStringResource, symbol: String?, selected: Bool,
                      showsLabels: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Group {
                if let symbol {
                    HStack(spacing: 5) {
                        Image(systemName: symbol)
                        if showsLabels {
                            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                        }
                    }
                } else {
                    Text(verbatim: "123").font(.system(size: 17 * scale, weight: .semibold, design: .rounded))
                }
            }
            .padding(.horizontal, 4)
            .frame(minWidth: showsLabels ? 106 : 44, maxWidth: .infinity, minHeight: 46 * scale)
            .background(RoundedRectangle(cornerRadius: 16).fill(selected ? Theme.accent : Theme.well))
            .foregroundStyle(selected ? Color.black : Theme.label)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#endif
