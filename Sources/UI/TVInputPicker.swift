import SwiftUI

struct TVInputPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let tv: TVDevice
    let session: UUID
    var returnToControls: (() -> Void)?

    @State private var inputs: [TVInput]?
    @State private var loading = true
    @State private var reload = 0
    @State private var switchingID: String?
    @State private var switchTask: Task<Void, Never>?
    @State private var switchFailed = false

    var body: some View {
        presentation
            .task(id: reload) {
                guard model.currentID == tv.id else { close(); return }
                loading = true
                let result = await model.externalInputs(in: session)
                guard !Task.isCancelled else { return }
                inputs = result
                loading = model.state == .connecting
            }
            .onChange(of: model.state) { _, state in
                if !state.isConnected && state != .connecting { loading = false }
            }
            .onChange(of: model.canShowInputs, initial: true) { _, available in
                if !available { close() }
            }
            .onDisappear { switchTask?.cancel() }
    }

    @ViewBuilder private var presentation: some View {
        #if os(iOS)
        if returnToControls != nil {
            panel
        } else if #available(iOS 18, *), UIDevice.current.userInterfaceIdiom == .pad {
            panel.frame(idealWidth: 420, idealHeight: 412).presentationSizing(.fitted)
        } else {
            NavigationStack { panel.duoVolumeToolbar() }
                .presentationDetents([.height(412), .large])
                .presentationDragIndicator(.visible)
        }
        #else
        panel.frame(width: 400, height: 412)
        #endif
    }

    private var panel: some View {
        VStack(spacing: 16) {
            #if os(iOS)
            RemoteToolHeader(title: "TV Inputs", closeTitle: "Close TV Inputs", tvName: tv.name,
                             closeDiameter: 48, close: close)
            #else
            HStack {
                VStack(alignment: .leading) {
                    Text("TV Inputs").font(.title2.bold())
                    Text(tv.name).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }
                    .accessibilityLabel("Close TV Inputs")
                    .keyboardShortcut(.cancelAction)
            }
            #endif
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let inputs, !inputs.isEmpty {
                if switchFailed {
                    Text("Couldn’t switch inputs. Try again.").foregroundStyle(Theme.power)
                }
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(inputs) { input in row(input) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                VStack(spacing: 12) {
                    Text(inputs == nil ? "Couldn’t load TV inputs." : "No inputs available.")
                        .foregroundStyle(Theme.secondary)
                    Button("Try again") {
                        if !model.state.isConnected { model.reconnect() }
                        reload += 1
                    }
                    .tint(Theme.accent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(Theme.label)
        .padding(20)
        .background(Theme.background.ignoresSafeArea())
    }

    private func close() {
        if let returnToControls { returnToControls() } else { dismiss() }
    }

    private func row(_ input: TVInput) -> some View {
        Button {
            select(input)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "cable.connector")
                    .font(.title2)
                    .foregroundStyle(input.isCurrent ? Theme.accent : Theme.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(input.name ?? input.port).font(.headline)
                    if input.name != nil {
                        Text(input.port).font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if switchingID == input.id {
                    ProgressView()
                } else if input.isCurrent {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 68)
            .background(input.isCurrent ? Theme.accent.opacity(0.12) : Theme.keyBottom,
                        in: RoundedRectangle(cornerRadius: Theme.corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(switchingID != nil)
        .accessibilityIdentifier("tvInput-" + input.id)
        .accessibilityAddTraits(input.isCurrent ? .isSelected : [])
    }

    private func select(_ input: TVInput) {
        guard switchingID == nil, model.currentID == tv.id else { return }
        switchingID = input.id
        switchFailed = false
        switchTask = Task {
            let success = await model.switchInput(to: input, in: session)
            guard !Task.isCancelled, session == model.inputSessionID else { return }
            switchingID = nil
            Haptics.outcome(success ? .success : .error)
            if success { close() } else { switchFailed = true }
        }
    }
}
