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
            Button("Use Steady Without a Microphone") {
                PermissionGuide.shared.close()
                player.choose(.steady)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.vertical, 17)
            .disabled(player.requestingAccess)
        }
        .padding(.bottom, 21)
    }

    private var primaryTitle: String {
        if blocked { return "Open Microphone Settings" }
        if player.permission == .authorized { return "Use Adaptive Masking" }
        return "Allow Microphone Access"
    }

    private var explanation: String {
        switch player.permission {
        case .restricted:
            "Your Mac restricts microphone access. Steady masking works without it."
        case .denied:
            "Turn on Double Active in Microphone settings to match nearby sounds. You can also play a steady mix without microphone access."
        default:
            "Double Active listens through your microphone and adjusts 16 bands of masking noise in real time. Audio stays on this Mac and is never saved."
        }
    }
}
