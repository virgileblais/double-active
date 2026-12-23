import SwiftUI

// The window supplies the macOS material behind this translucent wash.
// The same colors stay in place when the meters switch on and off.
struct Soundscape: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        ZStack {
            if opaque { Rectangle().fill(.windowBackground) }
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.42, 0], [1, 0],
                    [0, 0.48], [0.55, 0.55], [1, 0.4],
                    [0, 1], [0.58, 1], [1, 1],
                ],
                colors: scheme == .dark ? dark : light
            )
            .opacity(opaque ? 0.54 : scheme == .dark ? 0.63 : 0.48)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var dark: [Color] {
        [
            .init(red: 0.04, green: 0.17, blue: 0.25), .init(red: 0.07, green: 0.12, blue: 0.26), .init(red: 0.13, green: 0.09, blue: 0.26),
            .init(red: 0.00, green: 0.34, blue: 0.45), .init(red: 0.12, green: 0.24, blue: 0.49), .init(red: 0.31, green: 0.17, blue: 0.56),
            .init(red: 0.01, green: 0.09, blue: 0.19), .init(red: 0.03, green: 0.06, blue: 0.16), .init(red: 0.12, green: 0.08, blue: 0.27),
        ]
    }

    private var light: [Color] {
        [
            .white, .init(red: 0.91, green: 0.96, blue: 1), .init(red: 0.97, green: 0.94, blue: 1),
            .init(red: 0.58, green: 0.91, blue: 1), .init(red: 0.74, green: 0.82, blue: 1), .init(red: 0.85, green: 0.69, blue: 1),
            .init(red: 0.86, green: 0.94, blue: 1), .white, .init(red: 0.96, green: 0.91, blue: 1),
        ]
    }
}

struct AppArtwork: View {
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: 124, height: 124)
            .accessibilityHidden(true)
    }
}
