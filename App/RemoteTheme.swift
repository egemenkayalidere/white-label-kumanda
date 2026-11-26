import SwiftUI

enum RemoteTheme {
    static let background = Color(red: 0.038, green: 0.045, blue: 0.065)
    static let surface = Color(red: 0.080, green: 0.093, blue: 0.126)
    static let elevated = Color(red: 0.138, green: 0.153, blue: 0.200)
    static let outline = Color.white.opacity(0.14)
    static let secondary = Color(red: 0.72, green: 0.76, blue: 0.83)
    static let accent = Color(red: 1, green: 0.76, blue: 0.37)
    static let positive = Color(red: 0.47, green: 0.89, blue: 0.67)
    static let warning = Color(red: 1, green: 0.68, blue: 0.47)
    static let screen = Color.black
    static let cardRadius: CGFloat = 24
    static let keyRadius: CGFloat = 14
    static let inset: CGFloat = 16
    static let gap: CGFloat = 8
    static let minimumTouch: CGFloat = 44
    static let controlGap: CGFloat = 12
    static let remoteKeyHeight: CGFloat = 52
    static let mediaKeyMaxHeight: CGFloat = 88
    static let keyPressTravel: CGFloat = 2

    static var panelFill: LinearGradient {
        LinearGradient(colors: [surface, background], startPoint: .top, endPoint: .bottom)
    }
}

struct RemoteCard: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: RemoteTheme.cardRadius)
        content
            .background(RemoteTheme.panelFill, in: shape)
            .overlay {
                shape.strokeBorder(RemoteTheme.outline)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}
