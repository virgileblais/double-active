import Foundation

struct SoundLimit: Equatable, Sendable {
    static let range = 35...75
    static let standard = 55

    var enabled = true
    var decibels = standard

    // PHASE calibrates the stream to the top of the selectable range. Apply
    // the difference *after* normalization, so a change takes effect live
    // without restarting the microphone or raising the device volume.
    static var reference: Double { Double(range.upperBound) }

    var attenuation: Double {
        guard enabled else { return 1 }
        let target = Self.range.contains(decibels) ? decibels : Self.standard
        return pow(10, (Double(target) - Self.reference) / 20)
    }
}
