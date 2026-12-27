import Foundation

/// A replacement display, never a stream of arbitrary PTY output. Ghostty's
/// display_snapshot.zig exports complete rows, styles, palette, cursor and modes.
/// Only display data is consumed. In particular OSC never runs a client action.
nonisolated struct TerminalSnapshot: Sendable {
  struct Style: Equatable, Sendable {
    var foreground: UInt32?
    var background: UInt32?
    var bold = false
    var faint = false
    var italic = false
    var underline = false
    var strike = false
    var inverse = false
    var hidden = false
  }

  struct Cell: Equatable, Sendable {
    var character: Character
    var width: Int
    var style: Style
  }

  struct Modes: Equatable, Sendable {
    var applicationCursor = false
    var bracketedPaste = false
    var kitty = 0
    var modifyOtherKeys = false
  }

  let grid: MirrorGrid
  private(set) var lines: [[Cell]]
  private(set) var foreground: UInt32?
  private(set) var background: UInt32?
  private(set) var column = 0
  private(set) var row = 0
  private(set) var showsCursor = true
  private(set) var modes = Modes()
  private var style = Style()
  private var palette: [Int: UInt32] = [:]

  var text: String {
    lines.map { String($0.filter { $0.width > 0 }.map { $0.style.hidden ? " " : $0.character }) }
      .joined(separator: "\n")
  }

  init(frame: MirrorFrame, viewport: String? = nil) {
    grid = MirrorGrid(columns: frame.columns, rows: frame.rows)
    lines = Array(repeating: [], count: Int(frame.rows))
    consume(Array(frame.bytes))
    if let viewport {
      // A scrolled host viewport is separate from the live VT screen. This
      // side channel is plain text and must never be parsed as controls.
      lines = Array(repeating: [], count: Int(frame.rows))
      style = Style()
      for (index, line) in viewport.split(separator: "\n", omittingEmptySubsequences: false)
        .prefix(lines.count).enumerated()
      {
        column = 0
        row = index
        put(line)
      }
      showsCursor = false
    }
    column = max(0, min(column, Int(grid.columns) - 1))
    row = max(0, min(row, lines.count - 1))
    palette.removeAll()
  }

  private mutating func consume(_ bytes: [UInt8]) {
    var index = 0
    var saved = (0, 0)
    while index < bytes.count {
      let byte = bytes[index]
      index += 1
      switch byte {
      case 0x1B:
        guard index < bytes.count else { return }
        let kind = bytes[index]
        index += 1
        let start = index
        switch kind {
        case 0x5B:  // CSI
          while index < bytes.count && bytes[index] < 0x40 { index += 1 }
          guard index < bytes.count else { return }
          if index - start <= 256 {
            csi(bytes[index], String(decoding: bytes[start..<index], as: UTF8.self))
          }
          index += 1
        case 0x5D, 0x50, 0x5F, 0x5E:  // OSC, DCS, APC, PM
          while index < bytes.count && bytes[index] != 7
            && !(bytes[index] == 27 && index + 1 < bytes.count && bytes[index + 1] == 92)
          { index += 1 }
          if kind == 0x5D, index - start <= 96 {
            color(String(decoding: bytes[start..<index], as: UTF8.self))
          }
          if index < bytes.count { index += bytes[index] == 7 ? 1 : 2 }
        case 55: saved = (row, column)
        case 56: (row, column) = saved
        default: break
        }
      case 13: column = 0
      case 10: row += 1
      case 9: column = (column / 8 + 1) * 8
      case 32...126, 128...255:
        let start = index - 1
        while index < bytes.count && bytes[index] >= 32 && bytes[index] != 127 { index += 1 }
        put(String(decoding: bytes[start..<index], as: UTF8.self))
      default: break
      }
    }
  }

  private mutating func put(_ text: some StringProtocol) {
    guard lines.indices.contains(row) else { return }
    for character in text {
      guard column < Int(grid.columns) else { return }
      let width = Self.cellWidth(character)
      guard column + width <= Int(grid.columns) else { return }
      while lines[row].count < column + width {
        lines[row].append(Cell(character: " ", width: 1, style: Style()))
      }
      lines[row][column] = Cell(character: character, width: width, style: style)
      if width == 2 { lines[row][column + 1] = Cell(character: " ", width: 0, style: style) }
      column += width
    }
  }

  static func cellWidth(_ character: Character) -> Int {
    if character.isASCII { return 1 }
    guard let base = character.unicodeScalars.first else { return 1 }
    if base.properties.isEmojiPresentation || character.unicodeScalars.contains("\u{fe0f}") { return 2 }
    switch base.value {
    case 0x1100...0x115F, 0x2329...0x232A, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF,
      0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF01...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD:
      return 2
    default: return 1
    }
  }

  private mutating func color(_ payload: String) {
    let fields = payload.split(separator: ";")
    guard let rgb = fields.last, rgb.hasPrefix("rgb:") else { return }
    let values = rgb.dropFirst(4).split(separator: "/").compactMap { UInt8($0, radix: 16) }
    guard values.count == 3 else { return }
    let value = values.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    switch fields.first {
    case "4" where fields.count == 3:
      if let id = UInt8(fields[1]) { palette[Int(id)] = value }
    case "10": foreground = value
    case "11": background = value
    default: break
    }
  }

  private mutating func csi(_ final: UInt8, _ parameters: String) {
    let prefix = parameters.first
    let args = parameters.drop(while: { "?=>".contains($0) })
      .split(separator: ";", omittingEmptySubsequences: false)
    func value(_ index: Int) -> Int {
      guard args.indices.contains(index), let n = UInt16(args[index]) else { return 0 }
      return Int(n)
    }
    switch final {
    case 72, 102:
      row = max(0, value(0) - 1)
      column = max(0, value(1) - 1)
    case 104 where prefix == "?", 108 where prefix == "?":
      for mode in args {
        switch mode {
        case "1": modes.applicationCursor = final == 104
        case "25": showsCursor = final == 104
        case "2004": modes.bracketedPaste = final == 104
        default: break
        }
      }
    case 117 where prefix == "=": modes.kitty = value(0)
    case 109 where prefix == ">": modes.modifyOtherKeys = value(0) == 4 && value(1) == 2
    case 109:
      var i = 0
      while i < args.count {
        let fields = args[i].split(separator: ":").compactMap { Int($0) }
        let code = fields.first ?? 0
        if [38, 48, 58].contains(code) {
          let mode = fields.count > 1 ? fields[1] : value(i + 1)
          let count = mode == 2 ? 3 : 1
          let components = fields.count > 1 ? Array(fields.suffix(count)) : (0..<count).map { value(i + 2 + $0) }
          if fields.count == 1 { i += count + 1 }
          let color =
            mode == 2 ? components.reduce(UInt32(0)) { ($0 << 8) | UInt32(clamping: $1) } : palette[components[0]]
          if code == 38 { style.foreground = color }
          if code == 48 { style.background = color }
        } else {
          attribute(code)
        }
        i += 1
      }
    default: break
    }
  }

  private mutating func attribute(_ code: Int) {
    switch code {
    case 0: style = Style()
    case 1: style.bold = true
    case 2: style.faint = true
    case 3, 23: style.italic = code == 3
    case 4, 21, 24: style.underline = code != 24
    case 7, 27: style.inverse = code == 7
    case 8, 28: style.hidden = code == 8
    case 9, 29: style.strike = code == 9
    case 22:
      style.bold = false
      style.faint = false
    case 30...37: style.foreground = palette[code - 30]
    case 90...97: style.foreground = palette[code - 90 + 8]
    case 39: style.foreground = nil
    case 40...47: style.background = palette[code - 40]
    case 100...107: style.background = palette[code - 100 + 8]
    case 49: style.background = nil
    default: break
    }
  }
}
