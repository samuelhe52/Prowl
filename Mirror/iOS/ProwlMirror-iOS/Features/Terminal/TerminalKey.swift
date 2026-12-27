import UIKit

/// VT input is independent of the command service. Encode from the current
/// snapshot's keyboard modes, then use the same input transport as a Mac replica.
nonisolated enum TerminalKey: Equatable {
  case text(String)
  case paste(String)
  case up, down, left, right, home, end, pageUp, pageDown, insert, delete, backspace
  case escape, tab, enter
  case function(Int)

  struct Modifiers: OptionSet, Sendable {
    let rawValue: Int
    static let shift = Self(rawValue: 1)
    static let alt = Self(rawValue: 2)
    static let control = Self(rawValue: 4)
  }

  static func special(_ code: UIKeyboardHIDUsage) -> Self? {
    switch code {
    case .keyboardUpArrow: .up
    case .keyboardDownArrow: .down
    case .keyboardLeftArrow: .left
    case .keyboardRightArrow: .right
    case .keyboardHome: .home
    case .keyboardEnd: .end
    case .keyboardPageUp: .pageUp
    case .keyboardPageDown: .pageDown
    case .keyboardInsert: .insert
    case .keyboardDeleteForward: .delete
    case .keyboardDeleteOrBackspace: .backspace
    case .keyboardEscape: .escape
    case .keyboardTab: .tab
    case .keyboardReturnOrEnter, .keypadEnter: .enter
    case .keyboardF1, .keyboardF2, .keyboardF3, .keyboardF4, .keyboardF5, .keyboardF6,
      .keyboardF7, .keyboardF8, .keyboardF9, .keyboardF10, .keyboardF11, .keyboardF12:
      .function(code.rawValue - UIKeyboardHIDUsage.keyboardF1.rawValue + 1)
    default: nil
    }
  }

  func bytes(modifiers: Modifiers = [], modes: TerminalSnapshot.Modes = .init()) -> Data {
    Data(encode(modifiers, modes: modes).utf8)
  }

  private func encode(_ modifiers: Modifiers, modes: TerminalSnapshot.Modes) -> String {
    let esc = "\u{1B}"
    let csi = esc + "["
    let parameter = modifiers.rawValue + 1
    let prefix = modifiers.contains(.alt) ? esc : ""
    let allKeys = modes.kitty & 8 != 0
    let kitty = modes.kitty != 0
    // The key strip and committed keyboard input deliver complete strokes.
    // When the application requests key-up events, give it both halves.
    func released(_ code: UInt32, _ final: String, flags: Int, requiresAll: Bool = false) -> String {
      guard modes.kitty & 2 != 0, !requiresAll || allKeys else { return "" }
      return "\(csi)\(code);\(flags):3\(final)"
    }
    func modified(_ code: UInt32, requiresAll: Bool = false) -> String {
      if modes.modifyOtherKeys && !kitty {
        return "\(csi)27;\(parameter);\(code)~"
      }
      return csi + String(code) + (parameter == 1 ? "" : ";\(parameter)") + "u"
        + released(code, "u", flags: parameter, requiresAll: requiresAll)
    }
    func letter(_ final: String, application: Bool) -> String {
      let press =
        parameter == 1
        ? (application && !kitty ? esc + "O" : csi) + final
        : "\(csi)1;\(parameter)\(final)"
      return press + released(1, final, flags: parameter)
    }
    func tilde(_ code: UInt32) -> String {
      csi + String(code) + (parameter == 1 ? "" : ";\(parameter)") + "~" + released(code, "~", flags: parameter)
    }
    switch self {
    case .paste(let text):
      let clean = text.replacing("\u{1B}", with: "").replacing("\u{9B}", with: "")
      return modes.bracketedPaste ? "\(csi)200~\(clean)\(csi)201~" : clean
    case .text(let text):
      guard !text.isEmpty else { return "" }
      let value = modifiers.contains(.shift) ? text.uppercased() : text
      guard text.unicodeScalars.count == 1, let scalar = text.lowercased().unicodeScalars.first else {
        return prefix + value
      }
      let chord = !modifiers.subtracting(.shift).isEmpty
      if !kitty && modes.modifyOtherKeys, !modifiers.isEmpty, let actual = value.unicodeScalars.first {
        return modified(actual.value)
      }
      if kitty {
        var effective = modifiers
        if text != text.lowercased() { effective.insert(.shift) }
        let flags = effective.rawValue + 1
        let press =
          allKeys || chord
          ? csi + String(scalar.value) + (flags == 1 ? "" : ";\(flags)") + "u"
          : value
        return press + released(scalar.value, "u", flags: flags)
      }
      if modifiers.contains(.control), let byte = text.uppercased().utf8.first, byte < 128 {
        switch byte {
        case 32, 50: return prefix + "\u{0}"
        case 51...55: return prefix + String(UnicodeScalar(byte - 24))
        case 56, 63: return prefix + "\u{7F}"
        case 64...95: return prefix + String(UnicodeScalar(byte & 31))
        case 47: return prefix + "\u{1F}"
        default: break
        }
      }
      return prefix + value
    case .up: return letter("A", application: modes.applicationCursor)
    case .down: return letter("B", application: modes.applicationCursor)
    case .right: return letter("C", application: modes.applicationCursor)
    case .left: return letter("D", application: modes.applicationCursor)
    case .home: return letter("H", application: modes.applicationCursor)
    case .end: return letter("F", application: modes.applicationCursor)
    case .insert: return tilde(2)
    case .delete: return tilde(3)
    case .pageUp: return tilde(5)
    case .pageDown: return tilde(6)
    case .function(let number):
      guard (1...12).contains(number) else { return "" }
      if number == 3 && (kitty || parameter != 1) { return tilde(13) }
      if number <= 4 { return letter(["P", "Q", "R", "S"][number - 1], application: true) }
      return tilde([15, 17, 18, 19, 20, 21, 23, 24][number - 5])
    case .escape:
      if kitty { return modified(27) }
      return prefix + esc
    case .backspace:
      if allKeys || (kitty && parameter != 1) { return modified(127, requiresAll: true) }
      return prefix + (modifiers.contains(.control) ? "\u{8}" : "\u{7F}")
    case .tab:
      if allKeys || (kitty && parameter != 1) { return modified(9, requiresAll: true) }
      if modifiers.contains(.shift) { return prefix + csi + "Z" }
      return prefix + "\t"
    case .enter:
      if allKeys || (parameter != 1 && (kitty || modes.modifyOtherKeys)) {
        return modified(13, requiresAll: true)
      }
      return prefix + "\r"
    }
  }
}
