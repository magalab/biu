import Foundation

enum BiuLocalization {
  static let bundle: Bundle = {
    // The release DMG contains localizations in the signed app bundle. SwiftPM
    // debug and test builds keep them in the generated package resource bundle.
    #if BIU_USE_PACKAGE_RESOURCES
      if Bundle.main.url(forResource: "Localizable", withExtension: "strings") != nil {
        return .main
      }
      return .module
    #else
      return .main
    #endif
  }()
}
