import SwiftUI

struct PlayerView: View {
    let player: Player

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PlayerLayout(player: player) {
            Group {
                if let signal = player.signal, player.phase == .playing {
                    LiveWaveform(signal: signal)
                        .id(ObjectIdentifier(signal))
                } else {
                    Waveform(frame: .resting)
                        .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: player.phase == .playing)
        }
    }
}

struct PlayerLayout<Artwork: View>: View {
    let player: Player
    @ViewBuilder let artwork: () -> Artwork

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 7) {
                Text(title)
                    .font(.system(size: 29, weight: .semibold, design: .rounded))
                    .contentTransition(.opacity)
                if let error = player.message {
                    Text(error)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                } else if let output = player.route.output {
                    Label(output.name, systemImage: output.bluetooth ? "headphones" : "speaker.wave.2.fill")
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                } else {
                    Text("No audio output").foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 26)
            .frame(height: 70)

            artwork()
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .padding(.vertical, 16)

            Button { player.toggle() } label: {
                Image(systemName: player.requested ? "pause.fill" : "play.fill")
                    .font(.system(size: 29, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(Color(red: 0.03, green: 0.14, blue: 0.25))
                    .offset(x: player.requested ? 0 : 2)
                    .frame(width: 70, height: 70)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .tint(Color(red: 0.65, green: 0.94, blue: 1))
            .background(Color(red: 0.65, green: 0.94, blue: 1), in: Circle())
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(player.requested ? "Pause masking" : "Play masking")
            .help(player.requested ? "Pause (Space)" : "Play (Space)")
        }
    }

    private var title: String {
        switch player.phase {
        case .idle: "Paused"
        case .starting: "Starting…"
        case .playing: "Masking"
        case .reconnecting: "Reconnecting…"
        case .waiting:
            if player.route.muted { "Output muted" }
            else { player.route.output == nil ? "Waiting for output" : "Waiting for input" }
        case .stopping: "Pausing…"
        }
    }
}
