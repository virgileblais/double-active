import SwiftUI
import WidgetKit

@main
struct DoubleActiveControls: WidgetBundle {
    var body: some Widget { MaskingControl() }
}

struct MaskingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.virgileblais.DoubleActive.masking") {
            ControlWidgetButton(action: ToggleMaskingIntent()) {
                Label("Double Active", image: .doubleActiveControl)
            }
        }
        .displayName("Double Active")
        .description("Play or pause sound masking.")
    }
}
