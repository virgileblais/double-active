import Foundation

enum MaskingMode: String, CaseIterable, Identifiable {
    case adaptive = "Adaptive"
    case steady = "Steady"
    var id: Self { self }
}

struct Preferences: Equatable {
    var mix = Mix()
    var mode = MaskingMode.adaptive
    var inputID = ""
    var outputUID = ""
    var menuBar = true
    var completedSetup = false

    init(defaults: UserDefaults) {
        func number(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            guard let value = defaults.object(forKey: key) as? Double,
                range.contains(value)
            else { return fallback }
            return value
        }
        mix.level = number("level", 0...1, mix.level)
        mix.match = number("match", 0.1...1, mix.match)
        mix.protection = defaults.object(forKey: "protection") as? Bool ?? true
        mix.peak = Int(number("peak", -42 ... -3, Double(mix.peak)))
        mode = MaskingMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .adaptive
        inputID = defaults.string(forKey: "inputID") ?? ""
        outputUID = defaults.string(forKey: "outputUID") ?? ""
        menuBar = defaults.object(forKey: "menuBar") as? Bool ?? true
        completedSetup = defaults.bool(forKey: "completedSetup")
    }

    func save(to defaults: UserDefaults) {
        defaults.set(mix.level, forKey: "level")
        defaults.set(mix.match, forKey: "match")
        defaults.set(mix.protection, forKey: "protection")
        defaults.set(mix.peak, forKey: "peak")
        defaults.set(mode.rawValue, forKey: "mode")
        defaults.set(inputID, forKey: "inputID")
        defaults.set(outputUID, forKey: "outputUID")
        defaults.set(menuBar, forKey: "menuBar")
        defaults.set(completedSetup, forKey: "completedSetup")
    }

    var input: String? { mode == .adaptive ? inputID : nil }
}
