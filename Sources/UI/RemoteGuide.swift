import SwiftUI

struct RemoteGuide: View {
    let showsCursor: Bool

    var body: some View {
        List {
            #if os(iOS)
            guideRow("Switch controls", symbol: RemoteControlMode.standard.symbol,
                     text: "Choose D-pad or Joystick. Cursor is available on supported LG TVs.")
            guideRow("Quick tools", symbol: "square.grid.2x2.fill",
                     text: "Open Quick tools to choose Keyboard, Number pad, TV Apps or Watch.")
            #else
            guideRow("Switch controls", symbol: RemoteControlMode.standard.symbol,
                     text: "Use the switcher between Back and Home to choose Directional pad, Keyboard, Number pad or Eyes-free.")
            #endif
            guideRow("Use the joystick", symbol: RemoteControlMode.eyesFree.symbol,
                     text: joystickInstructions)
            if showsCursor {
                guideRow("Use the cursor", symbol: RemoteControlMode.cursor.symbol,
                         text: cursorInstructions)
            }
            guideRow("Open a TV app", symbol: "square.grid.2x2",
                     text: tvAppsInstructions)
        }
        .navigationTitle("How to use the remote")
        .duoVolumeToolbar()
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var joystickInstructions: LocalizedStringResource {
        #if os(macOS)
        "Click and drag from anywhere on the pad to move. Hold in that direction to repeat, then release to stop. Click for OK."
        #else
        "Drag from anywhere on the pad to move. Tap for OK or hold in a direction to repeat."
        #endif
    }

    private var cursorInstructions: LocalizedStringResource {
        #if os(macOS)
        "Click and drag to move the pointer. Click to select. Drag the strip beside the pad to scroll."
        #else
        "Drag to move the pointer and tap to click. Use the strip beside the pad to scroll."
        #endif
    }

    private var tvAppsInstructions: LocalizedStringResource {
        #if os(macOS)
        "Open the Watch tab and click All apps. If the tab is hidden, switch to Directional pad first."
        #else
        "Open TV Apps and choose an app to launch on your TV."
        #endif
    }

    private func guideRow(_ title: LocalizedStringResource, symbol: String, text: LocalizedStringResource) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Theme.accent)
        }
    }
}

struct RemoteGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    let showsCursor: Bool

    var body: some View {
        NavigationStack {
            RemoteGuide(showsCursor: showsCursor)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 320)
        #endif
    }
}
