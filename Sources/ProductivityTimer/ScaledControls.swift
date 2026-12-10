import SwiftUI
import TimerCore

/// Size of the window's chrome (bank, add-task row, bank popover, history) relative to
/// its smallest design. Follows the window like the tiles do; see `ContentView.uiScale`.
extension EnvironmentValues {
    @Entry var uiScale: Double = 1
}

extension Double {
    /// Native controls only come in a few sizes; pick the one nearest the scale.
    var controlSize: ControlSize {
        switch self {
        case ..<1.2: return .regular
        case ..<1.6: return .large
        default: return .extraLarge
        }
    }
}

/// Rounded input box drawn around a plain text field, sized by `scale`.
struct InputFieldChrome: ViewModifier {
    var icon: String? = nil
    var suffix: String? = nil
    var scale: Double = 1
    var height: Double = 40

    func body(content: Content) -> some View {
        let s = scale
        HStack(spacing: 6 * s) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 14 * s))
                    .foregroundStyle(.secondary)
            }
            content
                .textFieldStyle(.plain)
                .font(.system(size: 16 * s * height / 40))
            if let suffix {
                Text(suffix)
                    .font(.system(size: 12 * s))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10 * s)
        .frame(height: height * s)
        .background(RoundedRectangle(cornerRadius: 8 * s).fill(Color.primary.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 8 * s).strokeBorder(Color.primary.opacity(0.18)))
    }
}

/// Button that grows with `scale`; native bordered buttons stop at a few fixed sizes.
struct ScaledButtonStyle: ButtonStyle {
    var prominent = false
    var scale: Double = 1
    var height: Double = 28

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let s = scale
        let shape = RoundedRectangle(cornerRadius: 7 * s)
        configuration.label
            .font(.system(size: 13 * s * height / 28, weight: prominent ? .semibold : .regular))
            .lineLimit(1)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 12 * s)
            .frame(height: height * s)
            .background(shape.fill(prominent ? Color.accentColor : Color.primary.opacity(0.12)))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

/// Segmented control drawn by hand so it grows with `scale`.
struct ScaledSegmentedPicker<Value: Hashable & Identifiable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var scale: Double = 1

    var body: some View {
        let s = scale
        HStack(spacing: 2 * s) {
            ForEach(options) { option in
                let selected = option == selection
                Button {
                    selection = option
                } label: {
                    Text(title(option))
                        .font(.system(size: 13 * s, weight: selected ? .semibold : .regular))
                        .frame(maxWidth: .infinity)
                        .frame(height: 26 * s)
                        .background(
                            RoundedRectangle(cornerRadius: 6 * s)
                                .fill(selected ? Color.primary.opacity(0.18) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2 * s)
        .background(RoundedRectangle(cornerRadius: 8 * s).fill(Color.primary.opacity(0.07)))
    }
}

/// Time (and optionally date) entry that grows with `scale`; `DatePicker` stays one
/// size. Type "2:36 PM", "2:36p" or "14:36" (with a date, also "Dec 10, 2:36 PM"), or
/// step a minute with the arrows. Values outside `range` are clamped.
struct ScaledTimeField: View {
    @Binding var value: Date
    let range: ClosedRange<Date>
    let showDate: Bool
    var scale: Double = 1

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let s = scale
        HStack(spacing: 2 * s) {
            TextField("Time", text: $text)
                .focused($focused)
                .multilineTextAlignment(.trailing)
                .onSubmit(commit)
                .onChange(of: text) {
                    // Live while typing, so Return on the row's apply button uses it.
                    if focused, let d = ClockTimeFormat.parse(text, on: value, withDate: showDate),
                        range.contains(d), d != value {
                        value = d
                    }
                }
                .onChange(of: focused) { if !focused { commit() } }
                .fixedSize()
            VStack(spacing: 0) {
                stepButton("chevron.up", by: 60)
                stepButton("chevron.down", by: -60)
            }
        }
        .modifier(InputFieldChrome(scale: s, height: 26))
        .onAppear { text = display(value) }
        .onChange(of: value) { if !focused { text = display(value) } }
        .onChange(of: showDate) { text = display(value) }
    }

    private func stepButton(_ icon: String, by seconds: Double) -> some View {
        Button {
            value = clamp(value.addingTimeInterval(seconds))
        } label: {
            Image(systemName: icon)
                .font(.system(size: 7 * scale, weight: .bold))
                .frame(width: 12 * scale, height: 10 * scale)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func commit() {
        if let d = ClockTimeFormat.parse(text, on: value, withDate: showDate) { value = clamp(d) }
        text = display(value)
    }

    private func clamp(_ d: Date) -> Date { min(max(d, range.lowerBound), range.upperBound) }

    private func display(_ d: Date) -> String {
        let time = d.formatted(date: .omitted, time: .shortened)
        return showDate ? "\(d.formatted(.dateTime.month(.abbreviated).day())), \(time)" : time
    }

}

/// Choice list that grows with `scale`: a button showing the current choice, opening a
/// popover of options with a checkmark on the selected one.
struct ScaledChoiceButton<Value: Hashable>: View {
    let options: [Value]
    /// Options listed after a divider (e.g. a superseded snapshot).
    var extra: Value? = nil
    @Binding var selection: Value
    let title: (Value) -> String
    var scale: Double = 1
    @State private var open = false

    var body: some View {
        let s = scale
        Button {
            open.toggle()
        } label: {
            HStack(spacing: 6 * s) {
                Text(title(selection)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9 * s, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 13 * s))
            .padding(.horizontal, 8 * s)
            .frame(height: 26 * s)
            .background(RoundedRectangle(cornerRadius: 6 * s).fill(Color.primary.opacity(0.10)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(options, id: \.self) { row($0) }
                if let extra {
                    Divider().padding(.vertical, 4 * s)
                    row(extra)
                }
            }
            .padding(6 * s)
            .frame(minWidth: 220 * s)
        }
    }

    private func row(_ option: Value) -> some View {
        let s = scale
        return Button {
            selection = option
            open = false
        } label: {
            HStack(spacing: 6 * s) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11 * s, weight: .bold))
                    .opacity(option == selection ? 1 : 0)
                Text(title(option)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13 * s))
            .padding(.horizontal, 8 * s)
            .frame(height: 26 * s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
