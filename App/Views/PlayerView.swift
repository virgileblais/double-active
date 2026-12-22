import SwiftUI

struct PlayerView: View {
    @Bindable var player: Player
    @State private var showingSpectrum = false
    @State private var showingLimit = false
    @State private var priorLevel = 0.45

    var body: some View {
        VStack(spacing: 0) {
            modeMenu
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
            volume
                .padding(.horizontal, 38)
                .padding(.top, 26)
        }
        .padding(.vertical, 25)
    }

    private var modeMenu: some View {
        Menu {
            Picker("Masking mode", selection: Binding(
                get: { player.preferences.mode }, set: { player.choose($0) }
            )) {
                Label("Adaptive", systemImage: "waveform").tag(MaskingMode.adaptive)
                Label("Steady", systemImage: "water.waves").tag(MaskingMode.steady)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 7) {
                Text(player.preferences.mode.rawValue)
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                Image(systemName: "chevron.down.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
            }
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Choose Adaptive or Steady masking")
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
                        if let mic = player.feed?.microphone {
                            Label(mic, systemImage: "mic.fill").lineLimit(1)
                        } else {
                            Label("Playing without microphone", systemImage: "mic.slash")
                        }
                        Image(systemName: "chart.bar.fill").foregroundStyle(.cyan)
                    }
                }
                .buttonStyle(.plain)
                .help("View the masking mix")
                .accessibilityHint("Show the current frequency mix")
            } else if player.preferences.mode == .adaptive {
                Text("Matches the sounds around you")
            } else {
                Text("A constant mix with the microphone off")
            }
        }
        .font(.body)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 30) {
                Button { showingLimit.toggle() } label: {
                    Image(systemName: player.preferences.mix.protection ? "checkmark.shield" : "shield.slash")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(player.preferences.mix.protection ? Color.white : .orange)
                        .frame(width: 42, height: 42)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .background(.white.opacity(0.09), in: Circle())
                .help("Output limit")
                .accessibilityLabel("Output limit")
                .accessibilityValue(player.preferences.mix.protection ? "\(player.preferences.mix.peak) dBFS" : "Off")
                .popover(isPresented: $showingLimit) {
                    LimitControls(player: player)
                        .padding(20)
                        .frame(width: 324)
                }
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
                timer
            }
        }
    }

    private var timer: some View {
        Menu {
            if let stop = player.stopDate {
                Text("Stops at \(stop, style: .time)")
                Button("Cancel Timer") { player.scheduleStop(after: nil) }
                Divider()
            }
            ForEach([15, 30, 45, 60, 90, 120], id: \.self) { minutes in
                Button("\(minutes) minutes") {
                    if !player.requested { player.toggle() }
                    player.scheduleStop(after: TimeInterval(minutes * 60))
                }
            }
        } label: {
            Image(systemName: player.stopDate == nil ? "timer" : "timer.circle.fill")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(player.stopDate == nil ? Color.white : .cyan)
                .frame(width: 42, height: 42)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .help(player.requested ? "Sleep timer" : "Play with a sleep timer")
        .accessibilityLabel("Sleep timer")
        .overlay(alignment: .bottom) {
            let now = Date.now
            if let stop = player.stopDate, stop > now {
                Text(timerInterval: now...stop, countsDown: true)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.cyan)
                    .multilineTextAlignment(.center)
                    .frame(width: 56)
                    .offset(y: 18)
                    .allowsHitTesting(false)
            }
        }
    }

    private var volume: some View {
        HStack(spacing: 14) {
            Button {
                if player.preferences.mix.level > 0 {
                    priorLevel = player.preferences.mix.level
                    player.preferences.mix.level = 0
                } else {
                    player.preferences.mix.level = priorLevel
                }
            } label: {
                Image(systemName: volumeSymbol)
                    .font(.title3)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(player.preferences.mix.level > 0 ? "Mute masking" : "Unmute masking")
            .accessibilityLabel(player.preferences.mix.level > 0 ? "Mute masking" : "Unmute masking")
            Slider(value: $player.preferences.mix.level, in: 0...1)
                .tint(.white)
                .accessibilityLabel("Masking volume")
            Text(player.preferences.mix.level, format: .percent.precision(.fractionLength(0)))
                .font(.body.monospacedDigit().weight(.medium))
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
        .foregroundStyle(.white)
        .background(.white.opacity(0.08), in: Capsule())
        .glassEffect(.regular)
    }

    private var volumeSymbol: String {
        switch player.preferences.mix.level {
        case 0: "speaker.slash.fill"
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}
