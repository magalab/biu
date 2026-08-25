import AppKit
import SwiftUI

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
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    guard let field = field as? TemplateURLTextField else { return }
    guard field.stringValue != text else { return }
    field.stringValue = text
    field.updateTemplateHighlighting()
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: TemplateURLField

    init(parent: TemplateURLField) {
      self.parent = parent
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
