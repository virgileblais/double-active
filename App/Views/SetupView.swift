import SwiftUI

struct SetupView: View {
    let player: Player

    private var blocked: Bool { player.permission == .denied || player.permission == .restricted }

    var body: some View {
        VStack(spacing: 0) {
            if player.permission == .restricted { Spacer() }
            AppArtwork()
                .frame(height: 155)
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

struct SystemAudioSetup: View {
    let player: Player

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "speaker.wave.2.fill")
                .foregroundStyle(.primary)
                .font(.system(size: 42, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .padding(24)
                .glassEffect(.regular, in: .circle)
            Text("Reduce Loud Audio")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
            Text("Allow system audio access to reduce loud passages from apps on your Mac. This works even when masking is paused.")
                .frame(width: 350)
            Text("The starting limit is an estimated \(player.preferences.loudAudio.decibels) dBA. You can change it in Sound settings. Audio stays on this Mac.")
                .foregroundStyle(.secondary)
                .frame(width: 340)
            Button { player.setReductionEnabled(true) } label: {
                Text("Allow System Audio").fontWeight(.medium).foregroundStyle(.white).padding(.horizontal, 22)
            }
            .buttonStyle(.glassProminent)
            .tint(.blue)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 4)
            Button("Continue Without Reduction") { player.setReductionEnabled(false) }
                .buttonStyle(.link)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
}
