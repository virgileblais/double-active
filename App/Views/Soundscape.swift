import SwiftUI

struct Soundscape: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.068, green: 0.103, blue: 0.205),
                         Color(red: 0.033, green: 0.063, blue: 0.140)],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [Color.cyan.opacity(0.23), .clear],
                center: UnitPoint(x: 0.13, y: 0.44), startRadius: 0, endRadius: 280
            )
            RadialGradient(
                colors: [Color(red: 0.53, green: 0.30, blue: 1).opacity(0.32), .clear],
                center: UnitPoint(x: 0.87, y: 0.46), startRadius: 0, endRadius: 270
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// Static artwork for setup and pause. The spectrum only exists during capture.
struct AppArtwork: View {
    var body: some View {
        RadialGradient(
            colors: [.blue.opacity(0.32), .indigo.opacity(0.18), .clear],
            center: .center, startRadius: 36, endRadius: 175
        )
        .overlay {
            ForEach(0..<6) { ring in
                let side = CGFloat(152 + 34 * ring)
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [.cyan, .white.opacity(0.16), .purple],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .frame(width: side, height: side)
                    .opacity(0.35 - Double(ring) * 0.05)
            }
        }
        .clipped()
        .mask(
            LinearGradient(
                stops: [.init(color: .clear, location: 0), .init(color: .white, location: 0.16),
                        .init(color: .white, location: 0.84), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        )
        .overlay {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 124, height: 124)
                .shadow(color: .black.opacity(0.24), radius: 16, y: 9)
        }
        .accessibilityHidden(true)
    }
}
