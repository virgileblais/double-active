import SwiftUI

struct PlayerView: View {
    let player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = player.phase == .playing
        PlayerLayout(player: player, expansion: active ? 1 : 0) {
            LiveWaveform(signal: active ? player.signal : nil)
        }
        .animation(reduceMotion ? nil : .smooth(duration: active ? 0.62 : 0.48), value: active)
    }
}

// Keep the entire view hierarchy intact as the two measured traces unfold.
// The transport moves first on play and returns last on pause. Scaling is
// vertical only so every frequency retains its position during the transition.
struct PlayerLayout<Artwork: View>: View, Animatable {
    let player: Player
    nonisolated var expansion: Double
    @ViewBuilder let artwork: () -> Artwork
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated var animatableData: Double {
        get { expansion }
        set { expansion = newValue }
    }

    var body: some View {
        let travel = min(1, max(0, expansion * 1.25))
        let reveal = min(1, max(0, (expansion - 0.30) / 0.70))
        ZStack {
            artwork()
                .frame(maxWidth: .infinity)
                .frame(height: Waveform.height)
                .scaleEffect(x: 1, y: reduceMotion ? 1 : max(0.01, reveal))
                .opacity(reveal)
                .offset(y: -PlayerSize.height / 8)
                .allowsHitTesting(reveal == 1)

            VStack(spacing: 18) {
                Button { player.toggle() } label: {
                    Image(systemName: player.requested ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .medium))
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: player.requested)
                        .frame(width: 66, height: 66)
                        .contentShape(Circle())
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(player.requested ? "Pause masking" : "Play masking")
                .help(player.requested ? "Pause (Space)" : "Play (Space)")
                .scaleEffect(reduceMotion ? 1 : 1.14 - 0.14 * travel)

                device
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 22)
                    .frame(height: 34, alignment: .top)
            }
            // Center the visible group while reserving a second line for errors.
            .offset(y: 8 + travel * PlayerSize.height / 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func symbol(for output: AudioEndpoint) -> String {
        if output.name.localizedCaseInsensitiveContains("AirPods Max") { return "airpodsmax" }
        if output.name.localizedCaseInsensitiveContains("AirPods Pro") { return "airpodspro" }
        if output.name.localizedCaseInsensitiveContains("AirPods") { return "airpods" }
        return output.bluetooth ? "headphones" : "speaker.wave.2.fill"
    }

    @ViewBuilder private var device: some View {
        if let error = player.message {
            Text(error)
        } else if !player.hasResolvedRoute {
            ProgressView().controlSize(.small).accessibilityLabel("Finding audio devices")
        } else if player.phase == .waiting, player.route.muted {
            Label("Output muted", systemImage: "speaker.slash.fill")
        } else if player.phase == .waiting, player.route.input == nil, player.route.output != nil {
            Label("Waiting for a microphone", systemImage: "mic.slash.fill")
        } else if let output = player.route.output {
            Label(output.name, systemImage: symbol(for: output))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        } else {
            Text("No audio output").foregroundStyle(.secondary)
        }
    }
}
