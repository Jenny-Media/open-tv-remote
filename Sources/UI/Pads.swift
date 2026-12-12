import SwiftUI

enum PadMode: String, CaseIterable, Identifiable {
    case dpad, keyboard, keypad
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .dpad: "dpad.fill"
        case .keyboard: "keyboard.fill"
        case .keypad: "circle.grid.3x3.fill"
        }
    }

    var title: String {
        switch self {
        case .dpad: String(localized: "Directional pad")
        case .keyboard: String(localized: "Keyboard")
        case .keypad: String(localized: "Number pad")
        }
    }
}

// MARK: - D-pad

struct Wedge: InsettableShape {
    var direction: Angle
    var innerRatio: CGFloat = 0.44
    var gap: Angle = .degrees(2.2)
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let outer = r - insetAmount
        let inner = r * innerRatio + insetAmount
        let start = direction - .degrees(45) + gap
        let end = direction + .degrees(45) - gap
        var p = Path()
        p.addArc(center: c, radius: outer, startAngle: start, endAngle: end, clockwise: false)
        p.addArc(center: c, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> Wedge {
        var w = self
        w.insetAmount += amount
        return w
    }
}

struct DPadView: View {
    @Environment(AppModel.self) private var model
    var enabled = true
    var onPress: ((RemoteKey) -> Void)?

    private let directions: [(key: RemoteKey, angle: Double, symbol: String)] = [
        (.right, 0, "chevron.right"),
        (.down, 90, "chevron.down"),
        (.left, 180, "chevron.left"),
        (.up, 270, "chevron.up"),
    ]

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = size / 2
            let iconDistance = radius * (1 + 0.44) / 2
            let arrowSize = min(32, max(14, size * 0.115))
            let okSize = min(36, max(16, size * 0.125))
            ZStack {
                Circle()
                    .fill(Theme.well)
                    .overlay(Circle().strokeBorder(.white.opacity(0.04), lineWidth: 1))
                    .padding(-6)

                ForEach(directions, id: \.angle) { d in
                    KeyCap(shape: Wedge(direction: .degrees(d.angle)), enabled: enabled, accessibilityLabel: d.key.accessibilityName,
                           repeatAction: model.repeatAction(for: d.key)) {
                        (onPress ?? model.press)(d.key)
                    } label: {
                        Image(systemName: d.symbol)
                            .font(.system(size: arrowSize, weight: .bold))
                            .foregroundStyle(Theme.secondary.opacity(enabled ? 1 : 0.5))
                            .offset(x: cos(d.angle * .pi / 180) * iconDistance,
                                    y: sin(d.angle * .pi / 180) * iconDistance)
                    }
                }

                KeyCap(shape: Circle(), enabled: enabled, accessibilityLabel: "OK") {
                    (onPress ?? model.press)(.select)
                } label: {
                    Text("OK").font(.system(size: okSize, weight: .bold, design: .rounded))
                }
                .frame(width: size * 0.40, height: size * 0.40)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Keyboard

#if os(macOS)
struct KeyboardPadView: View {
    private let gap: CGFloat = 6
    private let maximumKeyHeight: CGFloat = 64
    @Environment(AppModel.self) private var model
    @State private var shifted = false
    @State private var showsSymbols = false

    private static let digits = "1234567890".map(String.init)
    private static let letters = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { $0.map(String.init) }
    private static let legacySymbols = [
        ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
        ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
        ["_", "\\", "|", "~", "<", ">", "€", "£", "•"],
        [".", ",", "?", "!", "'", "`", "¥"],
    ]

    var body: some View {
        VStack(spacing: 10) {
            controls
            GeometryReader { geometry in
                let rows = showsSymbols ? Self.legacySymbols : [Self.digits] + Self.letters
                let width = (geometry.size.width - gap * 9) / 10
                let editingWidth = width * 1.5 + gap / 2
                VStack(spacing: gap) {
                    ForEach(0..<(rows.count - 1), id: \.self) { index in
                        HStack(spacing: gap) { characters(rows[index], width: width) }
                    }
                    HStack(spacing: gap) {
                        if showsSymbols { Color.clear.frame(width: editingWidth) }
                        else { shiftButton.frame(width: editingWidth) }
                        let lastRow = rows[rows.count - 1]
                        let innerWidth = (10 * width + 9 * gap - 2 * editingWidth - 2 * gap - CGFloat(lastRow.count - 1) * gap)
                            / CGFloat(lastRow.count)
                        HStack(spacing: gap) { characters(lastRow, width: min(width, innerWidth)) }
                            .frame(maxWidth: .infinity)
                        deleteButton.frame(width: editingWidth)
                    }
                    HStack(spacing: gap) {
                        symbolsButton.frame(width: editingWidth)
                        spaceButton
                    }
                }
                .frame(maxHeight: CGFloat(rows.count + 1) * maximumKeyHeight + CGFloat(rows.count) * gap)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// A small D-pad for moving through results, with clear, delete and Return beside it.
    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                KeyboardClearButton()
                    .frame(minWidth: 44)
                    .frame(height: 52)
                    .frame(maxWidth: .infinity, maxHeight: 114, alignment: .top)
                DPadView().frame(width: 150, height: 150)
                VStack(spacing: 10) {
                    deleteButton.frame(height: 52)
                    returnButton.frame(height: 52)
                }
                .frame(minWidth: 44, maxWidth: .infinity)
            }
            .frame(height: 150)

            VStack(spacing: 8) {
                DPadView().frame(width: 108, height: 108)
                HStack(spacing: 6) {
                    KeyboardClearButton()
                    deleteButton
                    returnButton
                }
                .frame(height: 44)
            }
        }
    }

    private var deleteButton: some View {
        let deviceID = model.currentID
        let repeatDelete: (RemoteInputRequest) async -> Void = { request in
            guard request.canDispatch, model.currentID == deviceID else {
                request.cancel()
                return
            }
            await model.repeatTypeDelete(request: request)
        }
        return KeyCap(shape: keyShape, enabled: model.typesLive ? model.canSendTVDelete : !model.typed.isEmpty,
                      accessibilityLabel: String(localized: "Delete"), repeatAction: repeatDelete,
                      repeatRequiresCurrentConnection: model.typesLive) {
            model.typeDelete()
        } label: {
            Image(systemName: "delete.left").font(.system(size: 16, weight: .semibold))
        }
    }

    private var returnButton: some View {
        let label = model.typesLive ? String(localized: "Return") : String(localized: "Send text")
        return KeyCap(shape: keyShape, accessibilityLabel: label) { model.typeReturn() } label: {
            Image(systemName: "return").font(.system(size: 16, weight: .semibold))
        }
    }

    private var keyShape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    private func characters(_ row: [String], width: CGFloat) -> some View {
        ForEach(row, id: \.self) { c in
            let text = shifted && !showsSymbols ? c.uppercased() : c
            KeyCap(shape: keyShape, accessibilityLabel: text) {
                typeCharacter(text)
            } label: {
                Text(text)
            }
            .font(.system(size: 19, weight: .medium, design: .rounded))
            .frame(width: width)
        }
    }

    private func typeCharacter(_ text: String) {
        model.type(text)
        shifted = false
    }

    private var shiftButton: some View {
        KeyCap(shape: keyShape, accessibilityLabel: String(localized: "Shift")) { shifted.toggle() } label: {
            Image(systemName: shifted ? "shift.fill" : "shift").font(.system(size: 16, weight: .semibold))
        }
    }

    private var symbolsButton: some View {
        KeyCap(shape: keyShape, accessibilityLabel: showsSymbols ? String(localized: "Letters") : String(localized: "Numbers and symbols")) {
            showsSymbols.toggle()
        } label: {
            Text(showsSymbols ? "ABC" : "123").font(.system(size: 15, weight: .semibold, design: .rounded))
        }
    }

    private var spaceButton: some View {
        KeyCap(shape: keyShape, accessibilityLabel: String(localized: "Space")) { model.type(" ") } label: {
            Text("space").font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(Theme.secondary)
        }
    }
}

#endif

struct KeyboardClearButton: View {
    @Environment(AppModel.self) private var model
    var iconOnly = false
    var onClear: (() -> Void)?

    var body: some View {
        KeyCap(shape: RoundedRectangle(cornerRadius: 8, style: .continuous),
               enabled: model.canClearTypedText, accessibilityLabel: String(localized: "Clear typed text")) {
            (onClear ?? model.typeClear)()
        } label: {
            Group {
                if iconOnly {
                    Image(systemName: "eraser")
                } else {
                    Text("Clear")
                }
            }
            .font(.system(size: 15, weight: .semibold, design: .rounded))
        }
    }
}

// MARK: - Keypad

struct KeypadView: View {
    private static let rowSpacing: CGFloat = 10
    static let minimumHeight: CGFloat = 4 * 44 + 3 * rowSpacing

    @Environment(AppModel.self) private var model

    var body: some View {
        // Rows stretch to fill whatever height the pad gets.
        Grid(horizontalSpacing: 12, verticalSpacing: Self.rowSpacing) {
            ForEach(0..<3) { row in
                GridRow {
                    ForEach(1...3, id: \.self) { col in digit(row * 3 + col) }
                }
            }
            GridRow {
                KeyCap(accessibilityLabel: String(localized: "Back")) { model.press(.back) } label: {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 18, weight: .semibold))
                }
                digit(0)
                KeyCap(enabled: model.canSendTVDelete, accessibilityLabel: String(localized: "Delete"),
                       repeatAction: model.repeatAction(for: .backspace)) {
                    model.press(.backspace)
                } label: {
                    Image(systemName: "delete.left").font(.system(size: 18, weight: .semibold))
                }
            }
        }
    }

    private func digit(_ n: Int) -> some View {
        KeyCap(enabled: model.supports(.digit(n)), accessibilityLabel: "\(n)") { model.press(.digit(n)) } label: {
            Text("\(n)").font(.system(size: 24, weight: .semibold, design: .rounded))
        }
    }
}
