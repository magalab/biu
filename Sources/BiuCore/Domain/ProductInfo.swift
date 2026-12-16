import Foundation

public enum BiuProductInfo {
  private static let fallbackVersion = "0.4.2"

  /// The release script writes the final version to the app bundle's Info.plist.
  /// The fallback keeps `swift run` and unit tests useful before packaging.
  public static var version: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      ?? fallbackVersion
  }

  public static var defaultUserAgent: String { "biu/\(version)" }

  public static var defaultWindowSize: CGSize {
    CGSize(width: 1_420, height: 900)
  }
}
