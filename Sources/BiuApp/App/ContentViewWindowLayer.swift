import AppKit
import BiuCore
import SwiftUI

/// Provides the macOS window shell around the workspace content.
///
/// Window sizing and lifecycle effects are intentionally isolated from request/workspace state.
/// The shell owns only window-local persistence and forwards application lifecycle callbacks.
struct ContentViewWindowLayer<Content: View>: View {
  let content: Content
  let appLocale: Locale
  let appColorScheme: ColorScheme?
  @Binding var appearanceRaw: String
  let onShowDeveloperTools: () -> Void
  let onOpenSQLiteDatabase: () -> Void
  let onRestoreWorkspace: () -> Void
  let onDisappear: () -> Void

  @AppStorage("biu.window.launchBehavior")
  private var windowLaunchBehaviorRaw = BiuWindowLaunchBehavior.maximized.rawValue
  @AppStorage("biu.window.wasMaximized") private var windowWasMaximized = false
  @State private var mainWindowNumber: Int?
  @State private var didApplyWindowLaunchBehavior = false

  init(
    @ViewBuilder content: () -> Content,
    appLocale: Locale,
    appColorScheme: ColorScheme?,
    appearanceRaw: Binding<String>,
    onShowDeveloperTools: @escaping () -> Void,
    onOpenSQLiteDatabase: @escaping () -> Void,
    onRestoreWorkspace: @escaping () -> Void,
    onDisappear: @escaping () -> Void
  ) {
    self.content = content()
    self.appLocale = appLocale
    self.appColorScheme = appColorScheme
    self._appearanceRaw = appearanceRaw
    self.onShowDeveloperTools = onShowDeveloperTools
    self.onOpenSQLiteDatabase = onOpenSQLiteDatabase
    self.onRestoreWorkspace = onRestoreWorkspace
    self.onDisappear = onDisappear
  }

  var body: some View {
    content
      .environment(\.locale, appLocale)
      .preferredColorScheme(appColorScheme)
      .background {
        WindowAccessor { window in
          if mainWindowNumber != window.windowNumber {
            mainWindowNumber = window.windowNumber
          }
          applyWindowLaunchBehavior(to: window)
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) {
        notification in
        guard let window = notification.object as? NSWindow else { return }
        guard window.windowNumber == mainWindowNumber else { return }
        windowWasMaximized = window.isZoomed
      }
      .navigationTitle("")
      .toolbar {
        ToolbarItem(placement: .automatic) {
          Button("Developer Tools", systemImage: "wrench.and.screwdriver") {
            onShowDeveloperTools()
          }
          .help("Developer Tools")
        }
        ToolbarItem(placement: .automatic) {
          Button("Open SQLite database", systemImage: "cylinder.split.1x2") {
            onOpenSQLiteDatabase()
          }
          .help("Open SQLite database")
        }
        ToolbarItem(placement: .automatic) {
          BiuAppearanceToggle(appearanceRaw: $appearanceRaw)
        }
      }
      .task { @MainActor in
        onRestoreWorkspace()
      }
      .onDisappear(perform: onDisappear)
  }

  private func applyWindowLaunchBehavior(to window: NSWindow) {
    guard !didApplyWindowLaunchBehavior else { return }
    didApplyWindowLaunchBehavior = true
    let behavior =
      BiuWindowLaunchBehavior(rawValue: windowLaunchBehaviorRaw)
      ?? .maximized
    switch behavior {
    case .maximized:
      if !window.isZoomed { window.zoom(nil) }
    case .remembered:
      window.setFrameAutosaveName("Biu.MainWindow")
      if windowWasMaximized != window.isZoomed { window.zoom(nil) }
    case .defaultSize:
      if window.isZoomed { window.zoom(nil) }
      let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
      let size = BiuProductInfo.defaultWindowSize
      let width = min(size.width, visibleFrame?.width ?? size.width)
      let height = min(size.height, visibleFrame?.height ?? size.height)
      if let visibleFrame {
        let frame = NSRect(
          x: visibleFrame.midX - width / 2,
          y: visibleFrame.midY - height / 2,
          width: width,
          height: height)
        window.setFrame(frame, display: true)
      }
    }
  }
}

private struct WindowAccessor: NSViewRepresentable {
  let onResolve: (NSWindow) -> Void

  func makeNSView(context: Context) -> WindowResolvingView {
    WindowResolvingView(onResolve: onResolve)
  }

  func updateNSView(_ nsView: WindowResolvingView, context: Context) {
    nsView.onResolve = onResolve
    nsView.notifyWindowIfNeeded()
  }
}

private final class WindowResolvingView: NSView {
  var onResolve: (NSWindow) -> Void
  private var lastNotifiedWindowNumber: Int?

  init(onResolve: @escaping (NSWindow) -> Void) {
    self.onResolve = onResolve
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    notifyWindowIfNeeded()
  }

  func notifyWindowIfNeeded() {
    guard let window, lastNotifiedWindowNumber != window.windowNumber else { return }
    lastNotifiedWindowNumber = window.windowNumber
    Task { @MainActor [weak self, weak window] in
      guard let self, let window else { return }
      self.onResolve(window)
    }
  }
}
