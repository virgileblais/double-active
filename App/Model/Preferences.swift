import Foundation

struct Preferences: Equatable {
    var mix = Mix()
    var inputID = ""
    var outputUID = ""
    var menuBar = true

    init(defaults: UserDefaults) {
        func number(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            guard let value = defaults.object(forKey: key) as? Double,
                range.contains(value)
            else { return fallback }
            return value
        }
        mix.protection = defaults.object(forKey: "protection") as? Bool ?? true
        mix.peak = Int(number("peak", -42 ... -3, Double(mix.peak)))
        inputID = defaults.string(forKey: "inputID") ?? ""
        outputUID = defaults.string(forKey: "outputUID") ?? ""
        menuBar = defaults.object(forKey: "menuBar") as? Bool ?? true
    }

    func save(to defaults: UserDefaults) {
        defaults.set(mix.protection, forKey: "protection")
        defaults.set(mix.peak, forKey: "peak")
        defaults.set(inputID, forKey: "inputID")
        defaults.set(outputUID, forKey: "outputUID")
        defaults.set(menuBar, forKey: "menuBar")
    }
}
