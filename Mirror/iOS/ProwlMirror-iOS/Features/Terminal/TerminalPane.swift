import SwiftUI

struct TerminalPane: View {
  let session: MirrorSession
  let chooseTerminal: () -> Void
  @ScaledMetric(relativeTo: .footnote) private var pointSize: CGFloat = 13
  @Environment(\.verticalSizeClass) private var verticalSize
  @State private var keyboard = false
  @State private var modifiers: TerminalKey.Modifiers = []
  @State private var confirm = false
  @State private var tooLong = false

  private var terminal: MirrorTerminal { session.terminal }
  private var compact: Bool { keyboard && verticalSize == .compact }

  var body: some View {
    let metrics = TerminalMetrics(size: pointSize)
    VStack(spacing: 0) {
      if !compact { statusBar }
      if let problem = terminal.problem ?? session.scrollError {
        Text(problem).font(.caption).foregroundStyle(.secondary)
      }
      if let screen = terminal.screen {
        TerminalDisplay(screen: screen, revision: terminal.displayedSequence, metrics: metrics) {
          if session.canType { keyboard = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: MirrorGrid?.self) { geometry in
          MirrorGrid.fitting(geometry.size, cell: metrics.cell)
        } action: {
          terminal.measure($0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
          Color(uiColor: screen.background.map(UIColor.terminal) ?? .systemBackground), ignoresSafeAreaEdges: [])
      } else {
        Spacer()
        if session.status == .subscribing { ProgressView() }
        Spacer()
      }
      TerminalKeys(keyboard: $keyboard, modifiers: $modifiers) { send($0, physical: []) }
        .disabled(!session.canType)
    }
    .background(alignment: .topLeading) {
      TerminalKeyboard(focused: $keyboard, send: send)
        .frame(width: 1, height: 1)
    }
    .onChange(of: session.canType) { _, enabled in
      if !enabled {
        keyboard = false
        modifiers = []
      }
    }
    .confirmationDialog(
      "Let this device resize the terminal on the Mac?", isPresented: $confirm, titleVisibility: .visible
    ) {
      Button("Control Terminal Size") {
        chooseTerminal()
        terminal.control()
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The running program may redraw. The Mac keeps its split layout and regains control when you leave.")
    }
    .alert("Paste Too Long", isPresented: $tooLong) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Paste a smaller selection. The terminal accepts up to 64 KB at a time.")
    }
  }

  private var statusBar: some View {
    HStack(spacing: 12) {
      if session.supportsTerminalSize {
        Button {
          if terminal.wantsControl { terminal.observe() } else { confirm = true }
        } label: {
          Label(
            terminal.wantsControl ? "Control" : "Observe",
            systemImage: terminal.wantsControl ? "iphone" : "desktopcomputer")
        }
        .accessibilityIdentifier("terminal-size")
        .help(terminal.wantsControl ? "Restore the Mac’s terminal size" : "Use this device’s terminal size")
        .disabled(
          session.status != .live
            || (!terminal.wantsControl && (terminal.available == nil || terminal.pending != nil || session.isScrolling))
        )
      }
      if let grid = terminal.screen?.grid {
        Text("\(grid.columns) × \(grid.rows)").monospacedDigit()
          .accessibilityIdentifier("terminal-grid")
        if terminal.pending != nil || session.isScrolling {
          ProgressView().controlSize(.small)
        } else if let requested = terminal.requested, grid != requested {
          Text("Mac limit").foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
      if session.supportsRemoteScroll {
        Button("Scroll Up", systemImage: "chevron.up") { session.scroll(.upward) }.labelStyle(.iconOnly)
          .disabled(!session.canScroll(.upward)).help("Scroll the Mac pane up")
        Button("Scroll Down", systemImage: "chevron.down") { session.scroll(.downward) }.labelStyle(.iconOnly)
          .disabled(!session.canScroll(.downward)).help("Scroll the Mac pane down")
      }
    }
    .font(.subheadline)
    .labelStyle(.automatic)
    .lineLimit(1)
    .padding(.horizontal, 12)
    .frame(minHeight: 38)
  }

  private func send(_ key: TerminalKey, physical: TerminalKey.Modifiers) {
    guard session.canType, let screen = terminal.screen else { return }
    chooseTerminal()
    let bytes = key.bytes(modifiers: physical.union(modifiers), modes: screen.modes)
    modifiers = []
    guard bytes.count <= MirrorWire.maximumInput else {
      tooLong = true
      return
    }
    session.type(bytes)
  }
}

private struct TerminalKeys: View {
  @Binding var keyboard: Bool
  @Binding var modifiers: TerminalKey.Modifiers
  let press: (TerminalKey) -> Void

  var body: some View {
    HStack(spacing: 4) {
      Button {
        keyboard.toggle()
      } label: {
        Label(
          keyboard ? "Hide Keyboard" : "Show Keyboard",
          systemImage: keyboard ? "keyboard.chevron.compact.down" : "keyboard"
        )
        .labelStyle(.iconOnly).frame(minWidth: 34, minHeight: 32)
      }
      .accessibilityIdentifier("terminal-toggle-keyboard")
      .help(keyboard ? "Hide the keyboard" : "Type directly in the terminal")
      Divider().frame(height: 24)
      ScrollView(.horizontal) {
        HStack(spacing: 4) {
          key("Esc", .escape)
          key("Tab", .tab)
          modifier("Ctrl", .control)
          modifier("Alt", .alt)
          modifier("⇧", .shift)
          key("←", .left)
          key("↓", .down)
          key("↑", .up)
          key("→", .right)
          key("↵", .enter)
          key("⌫", .backspace)
          key("Home", .home)
          key("End", .end)
          key("PgUp", .pageUp)
          key("PgDn", .pageDown)
          key("Del", .delete)
          key("Ins", .insert)
          PasteButton(payloadType: String.self) { values in
            if let text = values.first { press(.paste(text)) }
          }
          .labelStyle(.iconOnly).help("Paste clipboard text into the terminal")
          ForEach(1...12, id: \.self) { number in key("F\(number)", .function(number)) }
        }
      }
      .scrollIndicators(.hidden)
    }
    .font(.footnote.monospaced().weight(.medium))
    .padding(.horizontal, 6)
    .padding(.vertical, 4)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func modifier(_ title: LocalizedStringKey, _ flag: TerminalKey.Modifiers) -> some View {
    Button {
      modifiers.formSymmetricDifference(flag)
    } label: {
      Text(title).frame(minWidth: 28, minHeight: 32).padding(.horizontal, 5)
        .background(
          modifiers.contains(flag) ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 8)
        )
        .foregroundStyle(modifiers.contains(flag) ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(modifiers.contains(flag) ? .isSelected : [])
    .help("Apply this modifier to the next key")
  }

  private func key(_ title: LocalizedStringKey, _ value: TerminalKey) -> some View {
    Button {
      press(value)
    } label: {
      Text(title).frame(minWidth: 27, minHeight: 32).padding(.horizontal, 4)
        .background(.quaternary, in: .rect(cornerRadius: 8))
    }
    .buttonStyle(.plain)
    .help("Press this key in the terminal")
  }
}
