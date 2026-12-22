import Foundation

struct Preferences: Equatable {
    var limit = SoundLimit()
    var menuBar = true

    init(defaults: UserDefaults) {
        // The former digital-peak values have no acoustic interpretation.
        // Upgrades start with calibrated playback and the default target.
        limit.enabled = defaults.object(forKey: "limitEnabled") as? Bool ?? true
        let target = defaults.integer(forKey: "targetSPL")
        if SoundLimit.range.contains(target) { limit.decibels = target }
        menuBar = defaults.object(forKey: "menuBar") as? Bool ?? true
    }

    func save(to defaults: UserDefaults) {
        defaults.set(limit.enabled, forKey: "limitEnabled")
        defaults.set(limit.decibels, forKey: "targetSPL")
        defaults.set(menuBar, forKey: "menuBar")
    }
}
