#if os(iOS)
import SwiftUI

/// Switch input behavior without changing the remote's navigation style or startup tool.
struct KeyboardInputPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            choice(.live, title: "Live Typing")
            choice(.compose, title: "Compose & Send")
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: 380)
        .background(Capsule().fill(Theme.well))
    }

    private func choice(_ mode: KeyboardInputMode, title: LocalizedStringResource) -> some View {
        let selected = model.keyboardInputMode == mode
        return Button {
            guard !selected else { return }
            Haptics.selection()
            model.selectKeyboardMode(mode)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(Capsule().fill(selected ? Color.white.opacity(0.14) : .clear))
                .foregroundStyle(selected ? Theme.accent : Theme.label)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(mode == .live && !model.canSendKeyboardPadText)
        .opacity(mode == .live && !model.canSendKeyboardPadText ? 0.45 : 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("keyboardInput-" + mode.rawValue)
    }
}

struct RemoteToolActions {
    let keyboard: () -> Void
    let numbers: () -> Void
    let apps: () -> Void
    let watch: () -> Void
    var fullWidth: Binding<Bool>?
    var offersTVControls = false
    var showPanelHeader = false
    var usesSystemToolbar = false
}

extension EnvironmentValues {
    @Entry var remoteTools: RemoteToolActions? = nil
}

struct RemoteToolsMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var scale
    let actions: RemoteToolActions
    @State private var showingControls = false

    var body: some View {
        Menu {
            if let fullWidth = actions.fullWidth {
                if fullWidth.wrappedValue {
                    Button("Side by Side", systemImage: "rectangle.split.2x1") { fullWidth.wrappedValue = false }
                    Button("TV Controls", systemImage: "av.remote.fill") { showingControls = true }
                } else {
                    Button("Full Width", systemImage: "arrow.left.and.right") { fullWidth.wrappedValue = true }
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
                .keyboardShortcut("2", modifiers: .command)
        } label: {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 19 * scale, weight: .semibold))
                .foregroundStyle(Theme.label)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(KeySurface(shape: RoundedRectangle(cornerRadius: 18)))
                .contentShape(Rectangle())
        }
        // Keep the same top-to-bottom order even when the menu opens by the hinge.
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Quick tools")
        .accessibilityIdentifier("remoteToolsMenu")
        .popover(isPresented: $showingControls) {
            TVControlsPanel(showsHeader: actions.showPanelHeader, usesSystemToolbar: actions.usesSystemToolbar)
                .frame(idealWidth: 340, idealHeight: actions.showPanelHeader ? 330 : 290)
                .environment(\.remoteControlScale, 1)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Direct switching and Done are available inside an open tool.
struct RemoteQuickTools: View {
    @Environment(AppModel.self) private var model
    @Environment(\.remoteControlScale) private var scale
    var showingApps = false
    var coveredBySheet = false
    let keyboard: () -> Void
    let numbers: () -> Void
    let apps: () -> Void
    let done: () -> Void

    private var activeMode: RemoteControlMode? {
        !showingApps && model.remoteControlMode.isTool ? model.remoteControlMode : nil
    }

    var body: some View {
        if coveredBySheet {
            // Keep the presenting view stable. Only the sheet owns interactive tools.
            Color.clear.frame(height: 46 * scale + 4).accessibilityHidden(true)
        } else {
            controls
        }
    }

    private var controls: some View {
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
