import AVFAudio
import CoreAudio
import Foundation

// This short-lived helper supplies a known signal to a muted, process-only
// Core Audio tap. It never opens an input. It cannot start playback without
// a matching output ID and a start byte from the parent after the tap starts.
func verifyRoute() throws {
    let system = AudioHardwareSystem.shared
    guard CommandLine.arguments.count == 2, let id = AudioDeviceID(CommandLine.arguments[1]),
          try system.defaultOutputDevice?.id == id, isatty(STDIN_FILENO) == 0 else { return }

    let engine = AVAudioEngine()
    try engine.outputNode.auAudioUnit.setDeviceID(id)
    let player = AVAudioPlayerNode()
    let format = engine.outputNode.outputFormat(forBus: 0)
    guard (8000...384000).contains(format.sampleRate), (1...32).contains(format.channelCount),
          !format.isInterleaved, format.commonFormat == .pcmFormatFloat32,
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * 0.25)),
          let channels = buffer.floatChannelData else { return }
    buffer.frameLength = buffer.frameCapacity
    for channel in 0..<Int(format.channelCount) {
        for frame in 0..<Int(buffer.frameLength) {
            // Even before Core Audio mutes this process, peak amplitude
            // is capped at -120 dBFS.
            channels[channel][frame] = 1e-6 * Float(sin(2 * .pi * 1000 * Double(frame) / format.sampleRate))
        }
    }
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    player.scheduleBuffer(buffer)

    var go: UInt8 = 0
    guard read(STDIN_FILENO, &go, 1) == 1, go == 1, getppid() != 1,
          try system.defaultOutputDevice?.id == id, engine.outputNode.auAudioUnit.deviceID == id
    else { return }
    try engine.start()
    player.play()
    Thread.sleep(forTimeInterval: 0.45)
    player.stop()
    engine.stop()
}

do { try verifyRoute() } catch { exit(1) }
