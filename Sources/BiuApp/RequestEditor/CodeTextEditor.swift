import AppKit
import SwiftUI

enum CodeSyntaxLanguage: Equatable {
  case plain
  case json
}

struct CodeTextEditor: NSViewRepresentable {
  @Binding var text: String
  let fontSize: CGFloat
  let syntax: CodeSyntaxLanguage
  let showsLineNumbers: Bool
  let isEditable: Bool

  init(
    text: Binding<String>,
    fontSize: CGFloat = NSFont.systemFontSize,
    syntax: CodeSyntaxLanguage = .plain,
    showsLineNumbers: Bool = false,
    isEditable: Bool = true
  ) {
    _text = text
    self.fontSize = fontSize
    self.syntax = syntax
    self.showsLineNumbers = showsLineNumbers
    self.isEditable = isEditable
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(text: $text, fontSize: fontSize, syntax: syntax)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = NSScrollView()
    scrollView.drawsBackground = false
    scrollView.clipsToBounds = true
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.borderType = .noBorder

    let textView = NSTextView()
    textView.delegate = context.coordinator
    textView.string = text
    textView.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    textView.textColor = .labelColor
    textView.backgroundColor = .clear
    textView.drawsBackground = false
    textView.isEditable = isEditable
    textView.isSelectable = true
    textView.isRichText = false
    textView.allowsUndo = true
    textView.importsGraphics = false
    textView.textContainerInset = NSSize(width: showsLineNumbers ? 12 : 8, height: 12)
    textView.textContainer?.lineFragmentPadding = 0
    textView.textContainer?.widthTracksTextView = true
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.minSize = NSSize(width: 0, height: 0)
    textView.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.autoresizingMask = [.width]
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticSpellingCorrectionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false

    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineSpacing = 4
    textView.defaultParagraphStyle = paragraphStyle
    textView.typingAttributes = [
      .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
      .foregroundColor: NSColor.labelColor,
      .paragraphStyle: paragraphStyle,
    ]

    context.coordinator.textView = textView
    scrollView.documentView = textView

    if showsLineNumbers {
      let ruler = CodeLineNumberRulerView(textView: textView)
      ruler.clipsToBounds = true
      scrollView.verticalRulerView = ruler
      scrollView.hasVerticalRuler = true
      scrollView.rulersVisible = true
      scrollView.contentView.postsBoundsChangedNotifications = true
      context.coordinator.rulerView = ruler
      context.coordinator.observeScroll(scrollView.contentView)
    }

    context.coordinator.applySyntaxHighlighting()
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    context.coordinator.text = $text
    context.coordinator.fontSize = fontSize
    context.coordinator.syntax = syntax
    guard let textView = scrollView.documentView as? NSTextView else { return }
    var needsHighlight = false
    if textView.string != text {
      let selectedRanges = textView.selectedRanges
      textView.string = text
      let length = (text as NSString).length
      let clampedRanges = selectedRanges.compactMap { value -> NSValue? in
        let range = value.rangeValue
        guard range.location <= length else { return nil }
        return NSValue(
          range: NSRange(
            location: range.location, length: min(range.length, length - range.location)))
      }
      if !clampedRanges.isEmpty {
        textView.selectedRanges = clampedRanges
      }
      needsHighlight = true
    }
    if textView.isEditable != isEditable {
      textView.isEditable = isEditable
    }
    if textView.font?.pointSize != fontSize {
      textView.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
      needsHighlight = true
    }
    if needsHighlight {
      context.coordinator.applySyntaxHighlighting()
    }
    context.coordinator.rulerView?.needsDisplay = true
  }

  static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
    coordinator.stopObserving()
  }

  @MainActor
  final class Coordinator: NSObject, NSTextViewDelegate {
    var text: Binding<String>
    var fontSize: CGFloat
    var syntax: CodeSyntaxLanguage
    weak var textView: NSTextView?
    weak var rulerView: CodeLineNumberRulerView?
    private var scrollObserver: NSObjectProtocol?

    private static let jsonTokenRegex = try? NSRegularExpression(
      pattern:
        #""(?:\\.|[^"\\])*"|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?|\b(?:true|false|null)\b|[\{\}\[\]:,]"#
    )

    init(text: Binding<String>, fontSize: CGFloat, syntax: CodeSyntaxLanguage) {
      self.text = text
      self.fontSize = fontSize
      self.syntax = syntax
    }

    func stopObserving() {
      if let scrollObserver {
        NotificationCenter.default.removeObserver(scrollObserver)
        self.scrollObserver = nil
      }
    }

    func observeScroll(_ clipView: NSClipView) {
      scrollObserver = NotificationCenter.default.addObserver(
        forName: NSView.boundsDidChangeNotification,
        object: clipView,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.rulerView?.needsDisplay = true
        }
      }
    }

    func textDidChange(_ notification: Notification) {
      guard let textView else { return }
      text.wrappedValue = textView.string
      applySyntaxHighlighting()
      rulerView?.needsDisplay = true
    }

    func applySyntaxHighlighting() {
      guard let textView, !textView.hasMarkedText(), let storage = textView.textStorage else {
        return
      }
      let source = storage.string as NSString
      let fullRange = NSRange(location: 0, length: source.length)
      let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
      let paragraphStyle = NSMutableParagraphStyle()
      paragraphStyle.lineSpacing = 4

      storage.beginEditing()
      storage.addAttributes(
        [
          .font: font,
          .foregroundColor: NSColor.labelColor,
          .paragraphStyle: paragraphStyle,
        ],
        range: fullRange)

      if syntax == .json, let regex = Self.jsonTokenRegex, source.length <= 200_000 {
        let matches = regex.matches(in: storage.string, range: fullRange)
        for match in matches {
          let token = source.substring(with: match.range)
          let color: NSColor
          if token.hasPrefix("\"") {
            let isKey = Self.nextNonWhitespaceIsColon(
              in: source, from: NSMaxRange(match.range))
            color = isKey ? .systemBlue : .systemGreen
          } else if token == "true" || token == "false" || token == "null" {
            color = .systemPurple
          } else if token.count == 1, "{}[]:,".contains(token) {
            color = .secondaryLabelColor
          } else {
            color = .systemOrange
          }
          storage.addAttribute(.foregroundColor, value: color, range: match.range)
        }
      }
      storage.endEditing()
    }

    private static func nextNonWhitespaceIsColon(in source: NSString, from index: Int) -> Bool {
      var cursor = index
      let length = source.length
      while cursor < length {
        let unit = source.character(at: cursor)
        if unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D {
          cursor += 1
          continue
        }
        return unit == 0x3A
      }
      return false
    }
  }
}

final class CodeLineNumberRulerView: NSRulerView {
  private weak var textView: NSTextView?

  init(textView: NSTextView) {
    self.textView = textView
    super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
    self.clientView = textView
    self.ruleThickness = 38
  }

  @available(*, unavailable)
  required init(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ dirtyRect: NSRect) {
    drawHashMarksAndLabels(in: dirtyRect)
  }

  override func drawHashMarksAndLabels(in rect: NSRect) {
    guard let textView,
      let layoutManager = textView.layoutManager,
      let textContainer = textView.textContainer
    else { return }

    let relativePoint = convert(NSPoint.zero, from: textView)
    let visibleRect = textView.visibleRect
    let text = textView.string as NSString

    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
      .foregroundColor: NSColor.tertiaryLabelColor,
    ]

    NSColor.separatorColor.withAlphaComponent(0.30).setFill()
    NSRect(x: bounds.width - 1, y: rect.minY, width: 1, height: rect.height).fill()

    let visibleGlyphRange = layoutManager.glyphRange(
      forBoundingRect: visibleRect, in: textContainer)
    let firstCharIndex = layoutManager.characterIndexForGlyph(at: visibleGlyphRange.location)

    var lineNumber = 1
    var scanIndex = 0
    while scanIndex < firstCharIndex {
      let lineRange = text.lineRange(for: NSRange(location: scanIndex, length: 0))
      scanIndex = NSMaxRange(lineRange)
      lineNumber += 1
    }

    var charIndex = firstCharIndex
    let maxCharIndex = NSMaxRange(
      layoutManager.characterRange(forGlyphRange: visibleGlyphRange, actualGlyphRange: nil))

    if text.length == 0 {
      drawLineNumber(
        1,
        y: relativePoint.y + textView.textContainerInset.height + 1,
        attributes: attributes)
      return
    }

    while charIndex < maxCharIndex {
      let lineRange = text.lineRange(for: NSRange(location: charIndex, length: 0))
      let glyphRange = layoutManager.glyphRange(
        forCharacterRange: lineRange, actualCharacterRange: nil)
      var lineRect = layoutManager.lineFragmentRect(
        forGlyphAt: glyphRange.location, effectiveRange: nil)
      lineRect.origin.y += textView.textContainerInset.height + relativePoint.y
      drawLineNumber(lineNumber, y: lineRect.minY + 1, attributes: attributes)
      charIndex = NSMaxRange(lineRange)
      lineNumber += 1
    }

    if text.length > 0 && text.character(at: text.length - 1) == 0x0A {
      let extraRect = layoutManager.extraLineFragmentRect
      if extraRect.height > 0 {
        let y = extraRect.minY + textView.textContainerInset.height + relativePoint.y + 1
        drawLineNumber(lineNumber, y: y, attributes: attributes)
      }
    }
  }

  private func drawLineNumber(
    _ number: Int, y: CGFloat, attributes: [NSAttributedString.Key: Any]
  ) {
    let label = "\(number)" as NSString
    let size = label.size(withAttributes: attributes)
    let x = ruleThickness - size.width - 10
    label.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
  }
}
