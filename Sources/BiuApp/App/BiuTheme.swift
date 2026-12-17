import SwiftUI

/// Centralized light/dark visual tokens for Biu's workspace chrome, panels, and controls.
struct BiuTheme: Sendable {
  let colorScheme: ColorScheme

  var isDark: Bool { colorScheme == .dark }

  var accent: Color {
    isDark
      ? Color(red: 0.376, green: 0.647, blue: 0.980)
      : Color(red: 0.145, green: 0.388, blue: 0.922)
  }

  var accentSoft: Color {
    accent.opacity(isDark ? 0.18 : 0.10)
  }

  var editorBackground: Color {
    isDark
      ? Color(red: 0.075, green: 0.078, blue: 0.090)
      : Color(red: 0.965, green: 0.969, blue: 0.976)
  }

  var sidebarBackground: Color {
    isDark
      ? Color(red: 0.086, green: 0.094, blue: 0.110)
      : Color(red: 0.957, green: 0.961, blue: 0.969)
  }

  var surface: Color {
    isDark
      ? Color(red: 0.094, green: 0.102, blue: 0.122)
      : Color.white
  }

  var surfaceRaised: Color {
    isDark
      ? Color(red: 0.122, green: 0.129, blue: 0.153)
      : Color.white
  }

  var inputSurface: Color {
    isDark
      ? Color(red: 0.075, green: 0.082, blue: 0.098)
      : Color(red: 0.984, green: 0.986, blue: 0.990)
  }

  var borderColor: Color {
    isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.09)
  }

  var dividerColor: Color {
    isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.065)
  }
}
