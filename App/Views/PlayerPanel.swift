import SwiftUI

struct PlayerPanel<Playback: View>: View {
    let player: Player
    let playback: Playback
    let openSettings: () -> Void

    var body: some View {
        ZStack {
            Soundscape()
            if player.permission == nil {
                ProgressView().controlSize(.small).accessibilityLabel("Checking microphone access")
            } else if player.needsMicrophoneSetup {
                SetupView(player: player)
            } else if player.needsAudioSetup {
                SystemAudioSetup(player: player)
            } else {
                playback
            }
        }
        .frame(width: PlayerSize.width, height: PlayerSize.height)
        .overlay(alignment: .topTrailing) {
            let unavailable = player.reduction == .unavailable
            Button(action: openSettings) {
                Image(systemName: unavailable ? "speaker.badge.exclamationmark" : "gearshape")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel(unavailable ? "Reduce Loud Audio unavailable. Open Settings" : "Settings")
            .help(unavailable ? "Reduce Loud Audio is unavailable. Open Sound settings to retry." : "Settings (⌘,)")
            .keyboardShortcut(",")
            .padding(12)
        }
    }
}
