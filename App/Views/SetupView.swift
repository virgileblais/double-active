import SwiftUI

struct SetupView: View {
    @Bindable var player: Player

    private var blocked: Bool { player.permission == .denied || player.permission == .restricted }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Waveform()
                    .frame(height: 155)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 112, height: 112)
                    .shadow(color: .black.opacity(0.26), radius: 18, y: 8)
                    .accessibilityHidden(true)
            }
            .padding(.top, 25)
            Text(blocked ? "Microphone access is off" : "Mask the noise around you")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .padding(.top, 16)
            Text(explanation)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.system(size: 14))
                .lineSpacing(3)
                .frame(width: 355)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            Spacer(minLength: 14)
            if player.permission != .restricted {
                Button {
                    if blocked {
                        PermissionGuide.shared.show(for: player)
                    } else {
                        Task { await player.requestMicrophone() }
                    }
                } label: {
                    Label(primaryTitle, systemImage: blocked ? "gear" : "mic.fill")
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 205, minHeight: 30)
                        .foregroundStyle(.white)
                }
                .tint(.blue)
                .background(.blue.gradient, in: Capsule())
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(player.requestingAccess)
            }
        }
        .padding(.bottom, 46)
    }

    private var primaryTitle: String {
        if blocked { return "Open Microphone Settings" }
        return "Allow Microphone Access"
    }

    private var explanation: String {
        switch player.permission {
        case .restricted:
            "This Mac restricts microphone access. Ask your administrator to allow Double Active to use a microphone."
        case .denied:
            "Turn on Double Active in Microphone settings. The microphone is only in use while you play."
        default:
            "While playing, Double Active uses your microphone to shape the sound to your surroundings. Audio stays on your Mac and is never saved."
        }
    }
}
