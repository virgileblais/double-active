import SwiftUI

struct SetupView: View {
    let player: Player

    private var blocked: Bool { player.permission == .denied || player.permission == .restricted }

    var body: some View {
        VStack(spacing: 16) {
            AppArtwork()
            Text(blocked ? "Microphone access is off" : "Mask the noise around you")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
            Text(explanation)
                .foregroundStyle(.secondary)
                .frame(width: 345)
                .lineSpacing(3)
                .font(.system(size: 14))
            if player.permission != .restricted {
                Button {
                    if blocked {
                        PermissionGuide.shared.show(for: player)
                    } else {
                        Task { await player.requestMicrophone() }
                    }
                } label: {
                    Text(blocked ? "Open Microphone Settings" : "Allow Microphone Access")
                        .fontWeight(.medium)
                        .padding(.horizontal, 22)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(player.requestingAccess)
                .padding(.top, 12)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var explanation: String {
        switch player.permission {
        case .restricted:
            "This Mac restricts microphone access. Ask your administrator to allow Double Active to use a microphone."
        case .denied:
            "Turn on Double Active in Microphone settings. The microphone is only in use while you play."
        default:
            "While playing, Double Active uses your microphone to match the sounds around you. Audio stays on this Mac and is never saved."
        }
    }
}

struct SystemAudioSetup: View {
    let player: Player

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 46, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .frame(height: 82)
                .accessibilityHidden(true)
            Text("Reduce Loud Audio")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
            Text("Allow system audio access to reduce loud passages from apps, even when masking is paused. Audio stays on this Mac.")
                .frame(width: 350)
            Text("The limit starts at an estimated \(player.preferences.loudAudio.decibels) dBA. You can adjust it in Sound settings.")
                .foregroundStyle(.secondary)
                .frame(width: 326)
            Button { player.setReductionEnabled(true) } label: {
                Text("Allow System Audio").fontWeight(.medium).padding(.horizontal, 22)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 8)
            Button("Continue Without Reduction") { player.setReductionEnabled(false) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
}
