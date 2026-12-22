import SwiftUI

struct LimitControls: View {
    @Bindable var player: Player
    @State private var confirming = false

    var body: some View {
        Section {
            Toggle("Limit masking level", isOn: Binding(
                get: { player.preferences.limit.enabled },
                set: { enabled in
                    if enabled {
                        player.preferences.limit.enabled = true
                    } else {
                        confirming = true
                    }
                }
            ))
            .toggleStyle(.switch)

            if player.preferences.limit.enabled {
                LabeledContent("Maximum target") {
                    if player.preferences.limit.decibels != SoundLimit.standard {
                        Button("Reset") { player.preferences.limit.decibels = SoundLimit.standard }
                            .help("Restore \(SoundLimit.standard) dB SPL")
                    }
                    Text("\(player.preferences.limit.decibels) dB SPL")
                        .monospacedDigit()
                        .frame(minWidth: 75, alignment: .trailing)
                    Stepper(
                        "Maximum target in dB SPL",
                        value: $player.preferences.limit.decibels, in: SoundLimit.range
                    )
                    .labelsHidden()
                    .accessibilityValue("\(player.preferences.limit.decibels) dB SPL")
                }
            }
        } header: {
            Text("Sound Level")
        } footer: {
            if player.preferences.limit.enabled {
                Text("macOS uses the current output’s calibration to target this sound pressure level for Double Active. Actual loudness at your ears can vary. This isn’t a hearing protection device.")
            } else {
                Text("The masking level is uncapped. Use your Mac’s volume keys to adjust playback.")
            }
        }
        .alert("Turn off the sound limit?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Turn Off", role: .destructive) { player.preferences.limit.enabled = false }
        } message: {
            Text("Masking may get louder. Lower your Mac’s volume first.")
        }
    }
}
