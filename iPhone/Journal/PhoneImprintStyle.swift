// The Mac and iPhone route imprints share projection, geographic detail and typography.
// These are the iPhone equivalents of the ink and motion tokens used by that shared view.
import SwiftUI
import UIKit

enum Ink {
    static var accent: Color { PhoneInk.accent }
    static var text: Color { PhoneInk.text }
    static var muted: Color { PhoneInk.muted }
    static var paper: Color { PhoneInk.paper }
    static var selected: Color { PhoneInk.surface }
    // Distinct land and water keep island coasts recognizable at the size of a journal page.
    static let sidebar = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.35, green: 0.45, blue: 0.46, alpha: 1)
            : UIColor(red: 0.97, green: 0.94, blue: 0.86, alpha: 1)
    })
    static let ocean = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.10, green: 0.20, blue: 0.25, alpha: 1)
            : UIColor(red: 0.67, green: 0.78, blue: 0.78, alpha: 1)
    })
    static var rule: Color { PhoneInk.line }
}

struct PhoneImprintMotion: Sendable {
    var reduced = false
    var reveal: Animation? { reduced ? nil : .spring(duration: 0.26, bounce: 0) }
}

private struct PhoneImprintMotionKey: EnvironmentKey {
    static let defaultValue = PhoneImprintMotion()
}

extension EnvironmentValues {
    var atlasMotion: PhoneImprintMotion {
        get { self[PhoneImprintMotionKey.self] }
        set { self[PhoneImprintMotionKey.self] = newValue }
    }
}
