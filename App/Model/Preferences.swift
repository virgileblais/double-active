import Foundation

struct Preferences: Equatable {
    var mix = Mix()
    var menuBar = true

    init(defaults: UserDefaults) {
        mix.protection = defaults.object(forKey: "protection") as? Bool ?? true
        let peak = defaults.integer(forKey: "peak")
        if (-42 ... -3).contains(peak) { mix.peak = peak }
        menuBar = defaults.object(forKey: "menuBar") as? Bool ?? true
    }

    func save(to defaults: UserDefaults) {
        defaults.set(mix.protection, forKey: "protection")
        defaults.set(mix.peak, forKey: "peak")
        defaults.set(menuBar, forKey: "menuBar")
    }
}
