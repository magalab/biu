import AppKit
import SwiftUI

extension Notification.Name {
  static let biuFocusURLField = Notification.Name("biu.focusURLField")
}

struct TemplateURLField: NSViewRepresentable {
  @Binding var text: String
  let onTextChanged: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSTextField {
    let field = TemplateURLTextField(frame: .zero)
    field.delegate = context.coordinator
    field.stringValue = text
    field.updateTemplateHighlighting()
    context.coordinator.observeFocus(for: field)
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    context.coordinator.parent = self
    guard let field = field as? TemplateURLTextField else { return }
    guard field.stringValue != text else { return }
    field.stringValue = text
    field.updateTemplateHighlighting()
  }

  static func dismantleNSView(_ nsView: NSTextField, coordinator: Coordinator) {
    coordinator.stopObserving()
  }

  @MainActor
  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: TemplateURLField
    private var focusObserver: NSObjectProtocol?

    init(parent: TemplateURLField) {
      self.parent = parent
    }

    func observeFocus(for field: NSTextField) {
      stopObserving()
      focusObserver = NotificationCenter.default.addObserver(
        forName: .biuFocusURLField,
        object: nil,
        queue: .main
      ) { [weak field] _ in
        MainActor.assumeIsolated {
          guard let field, let window = field.window, window.isKeyWindow else { return }
          window.makeFirstResponder(field)
          field.selectText(nil)
        }
      }
    }

    func stopObserving() {
      if let focusObserver {
        NotificationCenter.default.removeObserver(focusObserver)
        self.focusObserver = nil
      }
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? TemplateURLTextField else { return }
      parent.text = field.stringValue
      field.updateTemplateHighlighting()
      parent.onTextChanged()
    }
  }
}

private final class TemplateURLTextField: NSTextField {
  private static let templateRegex = try? NSRegularExpression(pattern: #"\{\{[^{}]+\}\}"#)

  override var acceptsFirstResponder: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    configure()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    configure()
  }

  func updateTemplateHighlighting() {
    let value = stringValue
    let baseFont = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    let attributed = NSMutableAttributedString(
      string: value,
      attributes: [
        .foregroundColor: NSColor.labelColor,
        .font: baseFont,
      ])
    let range = NSRange(location: 0, length: (value as NSString).length)
    if let templateRegex = Self.templateRegex {
      let tokenFont = NSFont.monospacedSystemFont(
        ofSize: NSFont.systemFontSize, weight: .semibold)
      for match in templateRegex.matches(in: value, range: range) {
        attributed.addAttributes(
          [.foregroundColor: NSColor.systemPurple, .font: tokenFont],
          range: match.range)
      }
    }
    attributedStringValue = attributed
  }

  private func configure() {
    isEditable = true
    isSelectable = true
    isBordered = false
    isBezeled = false
    drawsBackground = false
    focusRingType = .none
    usesSingleLineMode = true
    lineBreakMode = .byTruncatingTail
    allowsEditingTextAttributes = false
    importsGraphics = false
    textColor = .labelColor
    font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
  }
}
