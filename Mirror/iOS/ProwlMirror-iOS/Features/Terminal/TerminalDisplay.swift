import SwiftUI
import UIKit

struct TerminalMetrics {
  let font: UIFont
  let cell: CGSize

  init(size: CGFloat) {
    font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    cell = CGSize(
      width: ceil(("M" as NSString).size(withAttributes: [.font: font]).width),
      height: ceil(font.lineHeight))
  }
}

/// Draw only the visible rectangle. Even a large observed Mac grid never
/// allocates a bitmap the size of its entire scrollable content.
struct TerminalDisplay: UIViewRepresentable {
  let screen: TerminalSnapshot
  let revision: UInt64
  let metrics: TerminalMetrics
  let focus: () -> Void

  func makeUIView(context: Context) -> TerminalScrollView { TerminalScrollView() }

  func updateUIView(_ view: TerminalScrollView, context: Context) {
    view.install(screen, revision: revision, metrics: metrics, focus: focus)
  }
}

final class TerminalScrollView: UIScrollView {
  private let display = TerminalDrawingView()
  private var focus: (() -> Void)?
  private var revision: UInt64?
  private var cursor = CGRect.zero
  private var followCursor = false

  init() {
    super.init(frame: .zero)
    contentInsetAdjustmentBehavior = .never
    alwaysBounceVertical = false
    alwaysBounceHorizontal = false
    addSubview(display)
    display.isUserInteractionEnabled = false
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    isAccessibilityElement = true
    accessibilityLabel = String(localized: "Terminal")
    accessibilityIdentifier = "terminal-display"
    accessibilityHint = String(localized: "Double-tap to type in the terminal")
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func tapped() { focus?() }

  override func accessibilityActivate() -> Bool {
    focus?()
    return true
  }

  func install(
    _ screen: TerminalSnapshot, revision: UInt64, metrics: TerminalMetrics, focus: @escaping () -> Void
  ) {
    self.focus = focus
    guard self.revision != revision || display.metrics?.font != metrics.font else { return }
    self.revision = revision
    let cell = metrics.cell
    display.screen = screen
    display.metrics = metrics
    accessibilityValue = screen.text
    backgroundColor = display.paper
    contentSize = CGSize(
      width: CGFloat(screen.grid.columns) * cell.width, height: CGFloat(screen.grid.rows) * cell.height)
    let position = CGRect(
      origin: CGPoint(x: CGFloat(screen.column) * cell.width, y: CGFloat(screen.row) * cell.height),
      size: cell)
    followCursor = screen.showsCursor && cursor != position && !isDragging && !isDecelerating
    cursor = position
    setNeedsLayout()
    display.setNeedsDisplay()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // The first update can precede layout. Scrolling a zero-width viewport
    // would leave the first columns off-screen even on a short prompt.
    if followCursor && !bounds.isEmpty {
      followCursor = false
      scrollRectToVisible(cursor, animated: false)
    }
    if display.frame != bounds {
      display.frame = bounds
      display.offset = bounds.origin
      display.setNeedsDisplay()
    }
  }
}

private final class TerminalDrawingView: UIView {
  var screen: TerminalSnapshot?
  var metrics: TerminalMetrics?
  var offset = CGPoint.zero
  var paper: UIColor { screen?.background.map(UIColor.terminal) ?? .systemBackground }

  override func draw(_ rect: CGRect) {
    guard let screen, let metrics, let context = UIGraphicsGetCurrentContext() else { return }
    let cell = metrics.cell
    let ink = screen.foreground.map(UIColor.terminal) ?? UIColor.label
    let background = paper
    context.setFillColor(background.cgColor)
    context.fill(bounds)
    let top = max(0, Int(floor(offset.y / cell.height)))
    let bottom = min(screen.lines.count, Int(ceil((offset.y + bounds.height) / cell.height)))
    let left = max(0, Int(floor(offset.x / cell.width)) - 1)
    let right = min(Int(screen.grid.columns), Int(ceil((offset.x + bounds.width) / cell.width)))
    guard top < bottom, left < right else { return }
    context.translateBy(x: -offset.x, y: -offset.y)
    var fonts: [Int: UIFont] = [0: metrics.font]
    for row in top..<bottom {
      let y = CGFloat(row) * cell.height
      let line = screen.lines[row]
      for column in left..<right {
        let cursor = screen.showsCursor && screen.row == row && screen.column == column
        guard column < line.count || cursor else { break }
        let item = column < line.count ? line[column] : TerminalSnapshot.Cell(character: " ", width: 1, style: .init())
        guard item.width > 0 || cursor else { continue }
        let style = item.style
        let area = CGRect(
          x: CGFloat(column) * cell.width, y: y,
          width: CGFloat(max(1, item.width)) * cell.width, height: cell.height)
        var fg = style.foreground.map(UIColor.terminal) ?? ink
        var bg = style.background.map(UIColor.terminal) ?? background
        if style.inverse { swap(&fg, &bg) }
        if cursor { (fg, bg) = (background, ink) }
        if cursor || style.background != nil || style.inverse {
          context.setFillColor(bg.cgColor)
          context.fill(area)
        }
        if style.hidden || (item.character == " " && !style.underline && !style.strike) { continue }
        let key = (style.bold ? 1 : 0) + (style.italic ? 2 : 0)
        if fonts[key] == nil {
          var traits = metrics.font.fontDescriptor.symbolicTraits
          if style.bold { traits.insert(.traitBold) }
          if style.italic { traits.insert(.traitItalic) }
          if let descriptor = metrics.font.fontDescriptor.withSymbolicTraits(traits) {
            fonts[key] = UIFont(descriptor: descriptor, size: metrics.font.pointSize)
          }
        }
        let attributes: [NSAttributedString.Key: Any] = [
          .font: fonts[key] ?? metrics.font,
          .foregroundColor: style.faint ? fg.withAlphaComponent(0.6) : fg,
          .underlineStyle: style.underline ? 1 : 0,
          .strikethroughStyle: style.strike ? 1 : 0,
        ]
        (String(item.character) as NSString).draw(at: area.origin, withAttributes: attributes)
      }
      if screen.showsCursor, screen.row == row, screen.column > line.count {
        context.setFillColor(ink.cgColor)
        context.fill(CGRect(x: CGFloat(screen.column) * cell.width, y: y, width: cell.width, height: cell.height))
      }
    }
  }
}

extension UIColor {
  // These RGB values are terminal data from the Host's palette and SGR.
  static func terminal(_ rgb: UInt32) -> UIColor {
    UIColor(
      red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
}
