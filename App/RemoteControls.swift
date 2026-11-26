import SwiftUI

@MainActor
struct RemoteKeyFeedback {
    private let generator = UIImpactFeedbackGenerator(style: .heavy)

    func prepare() {
        generator.prepare()
    }

    func perform(_ action: () -> Void) {
        generator.impactOccurred()
        prepare()
        action()
    }
}

struct RemoteControls: View {
    let isReady: Bool
    let send: (RemoteInput) -> Void

    @State private var feedback = RemoteKeyFeedback()

    var body: some View {
        VStack(spacing: RemoteTheme.inset) {
            directionPad
            HStack(spacing: RemoteTheme.controlGap) {
                media("back", "Geri", "arrow.uturn.backward")
                media("play", "Oynat", "play.fill")
                media("pause", "Duraklat", "pause.fill")
            }
            .frame(maxHeight: RemoteTheme.mediaKeyMaxHeight)
        }
        .padding(RemoteTheme.inset)
        .frame(maxWidth: .infinity)
        .modifier(RemoteCard())
        .disabled(!isReady)
        .onAppear { if isReady { feedback.prepare() } }
        .onChange(of: isReady) { _, ready in
            if ready { feedback.prepare() }
        }
    }

    private var directionPad: some View {
        VStack(spacing: RemoteTheme.controlGap) {
            direction("up", "Yukarı", "chevron.up")
            HStack(spacing: RemoteTheme.controlGap) {
                direction("left", "Sol", "chevron.left")
                key("ok", "OK", primary: true) {
                    Text("OK")
                        .font(.title3.weight(.heavy).monospaced())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                direction("right", "Sağ", "chevron.right")
            }
            direction("down", "Aşağı", "chevron.down")
        }
        .padding(RemoteTheme.controlGap)
        .background(RemoteTheme.screen.opacity(0.56), in: RoundedRectangle(cornerRadius: RemoteTheme.keyRadius + RemoteTheme.gap))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Yön ve Seçim")
    }

    private func direction(_ code: String, _ label: String, _ icon: String) -> some View {
        key(code, label) {
            Image(systemName: icon).font(.body.weight(.bold))
        }
    }

    private func media(_ code: String, _ label: String, _ icon: String) -> some View {
        key(code, label) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.body.weight(.semibold))
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.vertical, RemoteTheme.gap)
        }
    }

    private func key<Content: View>(_ code: String, _ label: String, primary: Bool = false,
                                     @ViewBuilder content: () -> Content) -> some View {
        Button {
            feedback.perform { send(.key(code)) }
        } label: {
            let color = primary ? RemoteTheme.accent : RemoteTheme.elevated
            let shape = RoundedRectangle(cornerRadius: RemoteTheme.keyRadius)
            content()
                .foregroundStyle(primary ? RemoteTheme.background : .white)
                .frame(maxWidth: .infinity, minHeight: RemoteTheme.remoteKeyHeight, maxHeight: .infinity)
                .background(
                    LinearGradient(colors: [color, color.opacity(0.76)], startPoint: .top, endPoint: .bottom),
                    in: shape
                )
                .overlay { shape.strokeBorder(RemoteTheme.outline).allowsHitTesting(false) }
                .shadow(color: RemoteTheme.screen.opacity(0.55), radius: 2, y: 2)
                .contentShape(shape)
        }
        .buttonStyle(RemoteKeyStyle(pressTravel: RemoteTheme.keyPressTravel))
        .accessibilityLabel(label)
        .accessibilityIdentifier("remote-key-\(code)")
    }
}
