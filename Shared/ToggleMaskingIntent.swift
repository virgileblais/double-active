import AppIntents

// Compiled into both targets so WidgetKit can route the control to the owner
// of the audio session. AudioPlaybackIntent executes in the app on macOS 26.
struct ToggleMaskingIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause Masking"
    static let description = IntentDescription("Toggle sound masking in Double Active.")
    static var supportedModes: IntentModes { .background }

    #if compiler(>=6.4)
    @available(macOS 27, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    #endif

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !CONTROL_EXTENSION
        await AppDelegate.toggleFromSystem()
        #endif
        return .result()
    }
}
