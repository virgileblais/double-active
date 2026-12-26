import Foundation

struct Preferences: Equatable {
    var loudAudio = LoudAudio()
    var choseSystemAudio = false

    init(defaults: UserDefaults) {
        // An old masking-only gain is not a limit for music and other apps.
        // Ask before the first tap, including on upgrade. Preserve opt-outs.
        if let enabled = defaults.object(forKey: "reduceLoudAudio") as? Bool {
            loudAudio.enabled = enabled
            choseSystemAudio = true
        } else if defaults.object(forKey: "limitEnabled") as? Bool == false {
            loudAudio.enabled = false
            choseSystemAudio = true
        }
        let target = defaults.integer(forKey: "reductionDBA")
        if LoudAudio.range.contains(target) { loudAudio.decibels = target }
        if let references = defaults.dictionary(forKey: "outputReferences") as? [String: Int] {
            loudAudio.references = references.filter { LoudAudio.references.contains($0.value) }
        }
    }

    func save(to defaults: UserDefaults) {
        if choseSystemAudio { defaults.set(loudAudio.enabled, forKey: "reduceLoudAudio") }
        defaults.set(loudAudio.decibels, forKey: "reductionDBA")
        defaults.set(loudAudio.references, forKey: "outputReferences")
    }
}
