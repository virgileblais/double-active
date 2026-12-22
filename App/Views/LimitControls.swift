import SwiftUI

struct LimitControls: View {
    @Bindable var player: Player
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Limit loud sounds").font(.headline)
                Spacer()
                Toggle("Limit loud sounds", isOn: Binding(
                    get: { player.preferences.mix.protection },
                    set: { enabled in
                        if enabled {
                            player.preferences.mix.protection = true
                        } else {
                            confirming = true
                        }
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }
            if player.preferences.mix.protection {
                HStack {
                    Text("Peak limit")
                    Spacer()
                    Text("\(player.preferences.mix.peak) dBFS")
                        .monospacedDigit()
                    Stepper("Peak limit", value: $player.preferences.mix.peak, in: -42 ... -3)
                        .labelsHidden()
                }
                Slider(
                    value: Binding(
                        get: { Double(player.preferences.mix.peak) },
                        set: { player.preferences.mix.peak = Int($0.rounded()) }
                    ), in: -42 ... -3, step: 1
                )
                .labelsHidden()
                .accessibilityLabel("Peak limit")
                .accessibilityValue("\(player.preferences.mix.peak) dBFS")
            }
            Text("This caps Double Active’s digital peaks. Loudness at your ears also depends on your device and system volume. Start low.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !player.preferences.mix.protection || player.preferences.mix.peak != -18 {
                Button("Restore Default (−18 dBFS)") {
                    player.preferences.mix.peak = -18
                    player.preferences.mix.protection = true
                }
            }
        }
        .alert("Turn off the output limit?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Turn Off", role: .destructive) {
                player.disableLimit()
            }
        } message: {
            Text("Higher levels will be available. The volume slider will adjust to keep playback at its current level.")
        }
    }
}
