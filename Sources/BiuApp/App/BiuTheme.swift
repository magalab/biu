import SwiftUI

/// Centralized light/dark visual tokens for Biu's workspace chrome, panels, and controls.
struct BiuTheme: Sendable {
  let colorScheme: ColorScheme

  var isDark: Bool { colorScheme == .dark }

  var accent: Color {
    isDark
      ? Color(red: 0.486, green: 0.455, blue: 1.0)
      : Color(red: 0.310, green: 0.275, blue: 0.900)
  }

  var accentSoft: Color {
    accent.opacity(isDark ? 0.18 : 0.11)
  }

  var editorBackground: Color {
    isDark
      ? Color(red: 0.071, green: 0.075, blue: 0.086)
      : Color(red: 0.969, green: 0.973, blue: 0.980)
  }

  var sidebarBackground: Color {
    isDark
      ? Color(red: 0.086, green: 0.094, blue: 0.110)
      : Color(red: 0.957, green: 0.961, blue: 0.973)
  }

  var surface: Color {
    isDark
      ? Color(red: 0.094, green: 0.102, blue: 0.122)
      : Color(red: 0.980, green: 0.982, blue: 0.988)
  }

  var surfaceRaised: Color {
    isDark
      ? Color(red: 0.118, green: 0.125, blue: 0.153)
      : Color.white
  }

  var inputSurface: Color {
    isDark
      ? Color(red: 0.075, green: 0.082, blue: 0.098)
      : Color.white
  }

  var borderColor: Color {
    isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.09)
  }

  var dividerColor: Color {
    isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.065)
  }
}
