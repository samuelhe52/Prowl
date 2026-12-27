import SwiftUI
import UIKit

/// UIKit handles marked text, composition, dictation and the hardware layout.
/// Send committed text once. A partial IME composition never reaches the PTY.
struct TerminalKeyboard: UIViewRepresentable {
  @Binding var focused: Bool
  let send: (TerminalKey, TerminalKey.Modifiers) -> Void

  func makeUIView(context: Context) -> TerminalField {
    let field = TerminalField()
    field.accessibilityIdentifier = "terminal-keyboard"
    field.accessibilityLabel = String(localized: "Terminal keyboard")
    return field
  }

  func updateUIView(_ field: TerminalField, context: Context) {
    field.send = send
    field.focusChanged = { focused = $0 }
    field.wantsFocus = focused
    field.syncFocus()
  }
}

final class TerminalField: UITextField, UITextFieldDelegate {
  var send: ((TerminalKey, TerminalKey.Modifiers) -> Void)?
  var focusChanged: ((Bool) -> Void)?
  var wantsFocus = false

  init() {
    super.init(frame: .zero)
    autocorrectionType = .no
    autocapitalizationType = .none
    spellCheckingType = .no
    smartQuotesType = .no
    smartDashesType = .no
    smartInsertDeleteType = .no
    inlinePredictionType = .no
    textContentType = .none
    keyboardType = .default
    returnKeyType = .default
    borderStyle = .none
    textColor = .clear
    tintColor = .clear
    delegate = self
    addTarget(self, action: #selector(committed), for: .editingChanged)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    syncFocus()
  }

  func syncFocus() {
    guard window != nil, isFirstResponder != wantsFocus else { return }
    if wantsFocus { becomeFirstResponder() } else { resignFirstResponder() }
  }

  func textFieldDidEndEditing(_ textField: UITextField) {
    text = nil
    if wantsFocus { focusChanged?(false) }
  }

  @objc private func committed() {
    guard markedTextRange == nil, let value = text, !value.isEmpty else { return }
    text = nil
    send?(.text(value), [])
  }

  override func unmarkText() {
    super.unmarkText()
    committed()
  }

  override func deleteBackward() {
    if markedTextRange != nil || hasText { super.deleteBackward() } else { send?(.backspace, []) }
  }

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    send?(.enter, [])
    return false
  }

  override func paste(_ sender: Any?) {
    if let value = UIPasteboard.general.string { send?(.paste(value), []) }
  }

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    var remainder = presses
    for press in presses {
      guard markedTextRange == nil, let key = press.key, !key.modifierFlags.contains(.command) else { continue }
      var flags: TerminalKey.Modifiers = []
      if key.modifierFlags.contains(.shift) { flags.insert(.shift) }
      if key.modifierFlags.contains(.alternate) { flags.insert(.alt) }
      if key.modifierFlags.contains(.control) { flags.insert(.control) }
      if let special = TerminalKey.special(key.keyCode) {
        send?(special, flags)
      } else if !flags.intersection([.control, .alt]).isEmpty, !key.charactersIgnoringModifiers.isEmpty {
        send?(.text(key.charactersIgnoringModifiers), flags)
      } else {
        continue
      }
      remainder.remove(press)
    }
    if !remainder.isEmpty { super.pressesBegan(remainder, with: event) }
  }
}
