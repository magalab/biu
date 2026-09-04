import SwiftUI

enum BiuAppEnvironment {
  static func locale(for preference: BiuLanguagePreference) -> Locale {
    guard let identifier = preference.localeIdentifier else { return .current }
    return Locale(identifier: identifier)
  }

  static func colorScheme(for preference: BiuAppearancePreference) -> ColorScheme? {
    switch preference {
    case .system: return nil
    case .light: return .light
    case .dark: return .dark
    }
  }
}
