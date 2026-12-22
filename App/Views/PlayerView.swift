import SwiftUI

struct PlayerView: View {
    @Bindable var player: Player
    @State private var showingSpectrum = false

    var body: some View {
        VStack(spacing: 0) {
            Text(player.requested ? "Masking" : "Double Active")
                .font(.system(size: 32, weight: .semibold, design: .rounded))
            status
                .frame(height: 32)
            Waveform(signal: player.feed?.signal)
                .frame(height: 182)
                .overlay {
                    if player.feed != nil {
                        Button { showingSpectrum = true } label: {
                            Color.clear.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("View masking mix")
                        .help("Show the current frequency mix")
                    }
                }
                .popover(isPresented: $showingSpectrum) {
                    if let signal = player.feed?.signal { SpectrumView(signal: signal) }
                }
                .onChange(of: player.requested) { if !player.requested { showingSpectrum = false } }
            controls
                .padding(.top, 4)
        }
        .padding(.vertical, 25)
    }

    @ViewBuilder
    private var status: some View {
        Group {
            if let message = player.message {
                HStack(spacing: 10) {
                    Text(message)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if player.suggestOutput {
                        Menu("Choose Output") { OutputPicker(player: player).pickerStyle(.inline) }
                            .fixedSize()
                    }
                }
            } else if player.phase == .starting {
                Text("Starting…")
            } else if player.phase == .stopping {
                Text("Pausing…")
            } else if player.phase == .playing {
                Button { showingSpectrum = true } label: {
                    HStack(spacing: 8) {
                        Text(player.feed?.microphone ?? "").lineLimit(1)
                        Image(systemName: "chart.bar.fill").foregroundStyle(.cyan)
                    }
                }
                .buttonStyle(.plain)
                .help("View the masking mix")
                .accessibilityHint("Show the current frequency mix")
            } else {
                Text("Matches the sounds around you")
            }
        }
        .font(.body)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
    }

    private var controls: some View {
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
