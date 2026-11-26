import SwiftUI

struct LandscapeKeyboard: View {
    let rowHeight: CGFloat
    let isReady: Bool
    let feedback: RemoteKeyFeedback
    let send: (RemoteInput) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var shift = false
    @State private var symbols = false

    private let letters = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    private let marks = ["!@#$%^&*()", "-_+=[]{};", ":\u{22}/?,.'"]

    var body: some View {
        VStack(spacing: 4) {
            characters("1234567890")
            characters(symbols ? marks[0] : letters[0])
            characters(symbols ? marks[1] : letters[1])
            HStack(spacing: 4) {
                icon(shift ? "shift.fill" : "shift", label: "Büyük Harf", active: shift) { shift.toggle() }
                    .disabled(symbols)
                ForEach(Array((symbols ? marks[2] : letters[2]).enumerated()), id: \.offset) { _, char in
                    character(char)
                }
                icon("delete.left", label: "Sil") { send(.key("delete")) }
            }
            HStack(spacing: 4) {
                text(symbols ? "ABC" : "#+=", label: symbols ? "Harfler" : "Simgeler") {
                    symbols.toggle()
                    shift = false
                }
                text("Boşluk", label: "Boşluk") { send(.text(" ")) }
                    .frame(minWidth: 130)
                text("Enter", label: "Enter", active: true) { send(.key("enter")) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kumanda Klavyesi")
        .disabled(!isReady)
        .onAppear { if isReady { feedback.prepare() } }
        .onChange(of: isReady) { _, ready in
            if ready { feedback.prepare() }
        }
    }

    private func characters(_ row: String) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(row.enumerated()), id: \.offset) { _, char in character(char) }
        }
    }

    private func character(_ char: Character) -> some View {
        let value = shift ? String(char).uppercased() : String(char)
        return text(value, label: value) {
            send(.text(value))
        }
    }

    private func text(_ title: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        cap(label, active: active, action: action) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.72)
        }
    }

    private func icon(_ name: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        cap(label, active: active, action: action) {
            Image(systemName: name).font(.subheadline.weight(.semibold))
        }
    }

    private func cap<Content: View>(_ label: String, active: Bool, action: @escaping () -> Void,
                                    @ViewBuilder content: () -> Content) -> some View {
        Button {
            feedback.perform(action)
        } label: {
            content()
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .background(active ? RemoteTheme.accent : (contrast == .increased ? RemoteTheme.secondary.opacity(0.27) : RemoteTheme.elevated),
                            in: RoundedRectangle(cornerRadius: 7))
                .foregroundStyle(active ? RemoteTheme.background : Color.white)
        }
        .buttonStyle(RemoteKeyStyle())
        .accessibilityLabel(label)
    }
}
