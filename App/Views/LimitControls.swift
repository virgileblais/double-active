import SwiftUI

struct LimitControls: View {
    @Bindable var player: Player
    @State private var confirming = false
    @State private var calibrating: AudioEndpoint?

    var body: some View {
        Section {
            Toggle("Reduce Loud Audio", isOn: Binding(
                get: { player.preferences.loudAudio.enabled },
                set: { enabled in
                    if !enabled, case .active(_, let cut) = player.reduction, cut > 0 {
                        confirming = true
                    } else {
                        player.setReductionEnabled(enabled)
                    }
                }
            ))
            .toggleStyle(.switch)

            if player.preferences.loudAudio.enabled {
                let level = player.preferences.loudAudio.decibels
                VStack(spacing: 7) {
                    HStack {
                        Text("Estimated limit")
                        Spacer()
                        if level != LoudAudio.standard {
                            Button("Reset") { player.preferences.loudAudio.decibels = LoudAudio.standard }
                                .controlSize(.small)
                                .help("Restore \(LoudAudio.standard) dBA")
                        }
                        Text("\(level) dBA").fontWeight(.medium).monospacedDigit()
                    }
                    Slider(value: Binding(
                        get: { Double(player.preferences.loudAudio.decibels) },
                        set: { player.preferences.loudAudio.decibels = Int($0.rounded()) }
                    ), in: Double(LoudAudio.range.lowerBound)...Double(LoudAudio.range.upperBound), step: 1) {
                        Text("Estimated listening limit")
                    } minimumValueLabel: {
                        Image(systemName: "speaker.wave.1.fill")
                    } maximumValueLabel: {
                        Image(systemName: "speaker.wave.3.fill")
                    }
                    .labelsHidden()
                    .accessibilityValue("\(level) A-weighted decibels")
                }
                status
            }
        } footer: {
            if player.preferences.loudAudio.enabled {
                Text("Reduces loud passages from apps on the current output, even when masking is paused. Estimates depend on the device and its volume.")
            } else {
                Text("Apps play at their original level. Double Active isn’t accessing system audio.")
            }
        }
        .alert("Turn off Reduce Loud Audio?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Turn Off", role: .destructive) { player.setReductionEnabled(false) }
        } message: {
            Text("Your current audio will get louder. Lower the volume on your Mac first.")
        }
        .sheet(item: $calibrating) { output in
            CalibrationView(player: player, output: output)
        }
    }

    @ViewBuilder private var status: some View {
        switch player.reduction {
        case .off, .setup:
            Button("Allow System Audio…") { player.setReductionEnabled(true) }
        case .waitingForDevice:
            Text("Waiting for an audio output").foregroundStyle(.secondary)
        case .requestingAccess:
            HStack {
                ProgressView().controlSize(.small)
                Text("Connecting to system audio…")
            }
        case .unavailable:
            VStack(alignment: .leading, spacing: 7) {
                Text("Reduction unavailable")
                    .fontWeight(.medium)
                Text("Allow Double Active under System Audio Recording Only, then retry. Audio is playing without reduction.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open Privacy Settings…") { PermissionGuide.shared.show(for: player, systemAudio: true) }
                    Button("Retry") { player.retryReduction() }
                }
            }
        case .active(let level, let reduction):
            HStack {
                if player.route.muted {
                    Label("Output muted", systemImage: "speaker.slash.fill")
                } else if reduction > 0 {
                    Label("Reduced by \(reduction) dB", systemImage: "speaker.minus.fill")
                } else {
                    Label("Active", systemImage: "checkmark.circle")
                }
                if let level, !player.route.muted { Text("≈ \(level) dBA").monospacedDigit().foregroundStyle(.secondary) }
                Spacer()
                Button("Calibrate…") { calibrating = player.route.output }
            }
        }
    }
}

private struct CalibrationView: View {
    @Bindable var player: Player
    let output: AudioEndpoint
    @State private var measured: Int?
    @Environment(\.dismiss) private var dismiss

    private var current: Int? {
        guard !player.route.muted, output == player.route.output,
              case .active(let level, _) = player.reduction else { return nil }
        return level
    }

    private var adjusted: Int? {
        guard let measured, let current else { return nil }
        return player.preferences.loudAudio.adjustedReference(for: output.uid, measured: measured, estimate: current)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Calibrate \(output.name)").font(.title2.bold())
            Text("Play a steady sound at your usual volume. Enter the A-weighted level measured with a calibrated headphone coupler or a sound level meter at your listening position for speakers.")
                .fixedSize(horizontal: false, vertical: true)
            LabeledContent("Current estimate", value: current.map { "\($0) dBA" } ?? "Waiting for audio")
            LabeledContent("Measured level") {
                TextField("dBA", value: $measured, format: .number)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 62)
                Text("dBA")
            }
            Text("This adjustment is saved for this output only. If you don’t have a measurement, use the default estimate.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if player.preferences.loudAudio.references[output.uid] != nil {
                    Button("Use Default") {
                        player.preferences.loudAudio.references.removeValue(forKey: output.uid)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if let adjusted { player.preferences.loudAudio.references[output.uid] = adjusted }
                    dismiss()
                }
                .disabled(adjusted == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 408)
        .onChange(of: player.route.output) { _, newValue in
            if newValue != output { dismiss() }
        }
    }
}
