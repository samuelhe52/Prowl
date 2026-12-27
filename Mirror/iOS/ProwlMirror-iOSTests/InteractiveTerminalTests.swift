import Foundation
import Testing
import UIKit

@testable import ProwlMirror_iOS

@MainActor
struct InteractiveTerminalTests {
  private func snapshot(_ text: String, viewport: String? = nil) -> TerminalSnapshot {
    TerminalSnapshot(frame: .init(columns: 40, rows: 10, bytes: Data(text.utf8)), viewport: viewport)
  }

  @Test func ghosttyDisplaySnapshotReplacesRowsStylesAndCursor() {
    let esc = "\u{1B}"
    let frame = snapshot(
      "\(esc)]4;1;rgb:fa/1a/23\(esc)\\\(esc)]11;rgb:10/20/30\(esc)\\"
        + "\(esc)[?1h\(esc)[?2004h\(esc)[1;31m你e\u{301}🌍\(esc)[0m\r\n\r\n"
        + "\(esc)[38;2;12;34;56;48;5;1;4mtest\(esc)[0m\(esc)[5;19H\(esc)[=3;1u")
    #expect(frame.lines[0].count == 5)
    #expect(frame.lines[0][0].width == 2)
    #expect(frame.lines[0][0].style.foreground == 0xFA1A23)
    #expect(frame.lines[0][0].style.bold)
    #expect(frame.lines[0][2].character == "é")
    #expect(frame.lines[1].isEmpty)
    #expect(frame.lines[2][0].style.foreground == 0x0C2238)
    #expect(frame.lines[2][0].style.background == 0xFA1A23)
    #expect(frame.lines[2][0].style.underline)
    #expect(frame.background == 0x102030)
    #expect(frame.row == 4 && frame.column == 18)
    #expect(frame.showsCursor)
    #expect(frame.modes.applicationCursor && frame.modes.bracketedPaste && frame.modes.kitty == 3)
    let next = snapshot("\(esc)[?25l\(esc)[?1049hTUI")
    #expect(!next.showsCursor)
    #expect(next.lines[2].isEmpty)
    #expect(next.lines[0][0].style == .init())
    #expect(next.modes == .init())
  }

  @Test func boundedFrameAndPlainScrolledViewport() {
    let live = "\u{1B}[?2004hlive\u{1B}[1;1H"
    let scrolled = snapshot(live, viewport: "earlier\nrow two")
    #expect(scrolled.text.hasPrefix("earlier\nrow two"))
    #expect(scrolled.modes.bracketedPaste)
    #expect(!scrolled.showsCursor)
    let strange = snapshot("\u{1B}[65535;65535Hbad\u{1B}[Hok\u{1B}]52;c;contents\u{7}\u{1B}[38:2::1:2:3m!")
    #expect(strange.text.hasPrefix("ok!"))
    #expect(strange.lines[0].last?.style.foreground == 0x010203)
    #expect(snapshot(String(repeating: "a", count: 250)).lines[0].count == 40)
  }

  @Test func keysRespectApplicationModeAndModifiers() {
    let app = snapshot("\u{1B}[?1h\u{1B}[?2004h").modes
    let kitty = snapshot("\u{1B}[=1;1u").modes
    #expect(TerminalKey.up.bytes() == Data("\u{1B}[A".utf8))
    #expect(TerminalKey.up.bytes(modes: app) == Data("\u{1B}OA".utf8))
    #expect(TerminalKey.left.bytes(modifiers: [.control, .shift]) == Data("\u{1B}[1;6D".utf8))
    #expect(TerminalKey.text("c").bytes(modifiers: .control) == Data([3]))
    #expect(TerminalKey.text("b").bytes(modifiers: .alt) == Data([27, 98]))
    #expect(TerminalKey.text(" ").bytes(modifiers: .control) == Data([0]))
    #expect(TerminalKey.tab.bytes(modifiers: .shift) == Data("\u{1B}[Z".utf8))
    #expect(TerminalKey.enter.bytes(modifiers: .shift, modes: kitty) == Data("\u{1B}[13;2u".utf8))
    let events = snapshot("\u{1B}[=11;1u").modes
    #expect(TerminalKey.enter.bytes(modes: events) == Data("\u{1B}[13u\u{1B}[13;1:3u".utf8))
    let xterm = snapshot("\u{1B}[>4;2m").modes
    #expect(TerminalKey.text("h").bytes(modifiers: [.control, .shift], modes: xterm) == Data("\u{1B}[27;6;72~".utf8))
    #expect(TerminalKey.function(3).bytes(modifiers: .control) == Data("\u{1B}[13;5~".utf8))
    #expect(TerminalKey.special(.keyboardF12)?.bytes() == Data("\u{1B}[24~".utf8))
    #expect(TerminalKey.paste("你好\n\u{1B}").bytes(modes: app) == Data("\u{1B}[200~你好\n\u{1B}[201~".utf8))
  }

  @Test func gridUsesOnlyWholeCellsAndBoundsRequests() {
    let cell = CGSize(width: 9, height: 18)
    #expect(MirrorGrid.fitting(.init(width: 361, height: 199), cell: cell) == .init(columns: 40, rows: 11))
    #expect(MirrorGrid.fitting(.init(width: 360, height: 71), cell: cell) == nil)
    #expect(MirrorGrid.fitting(.init(width: 179, height: 100), cell: cell) == nil)
    #expect(MirrorGrid.fitting(.init(width: 4000, height: 3000), cell: cell) == .init(columns: 240, rows: 120))
  }

  @Test(.timeLimit(.minutes(1))) func resizeCoalescesHoldsAndReleases() async throws {
    let clock = HostTestClock()
    let terminal = MirrorTerminal(clock: clock)
    var sent: [MirrorTerminalSize] = []
    terminal.send = { if case .terminalSize(let size) = $0 { sent.append(size) } }
    let id = UUID()
    terminal.start(id, canResize: true)
    terminal.measure(.init(columns: 40, rows: 26))
    #expect(sent.isEmpty)
    terminal.control()
    let first = try #require(sent.first)
    #expect(first.grid == .init(columns: 40, rows: 26))
    #expect(terminal.confirm(.init(subscriptionID: id, requestID: first.requestID, sequence: 2), sequence: 2))
    terminal.measure(.init(columns: 40, rows: 19))
    await clock.waitForSleep(of: .milliseconds(120))
    terminal.measure(nil)
    terminal.measure(.init(columns: 40, rows: 26))
    await clock.waitForSleep(of: .milliseconds(120))
    await clock.advance()
    #expect(sent.count == 1)
    terminal.measure(.init(columns: 86, rows: 12))
    await clock.waitForSleep(of: .milliseconds(120))
    await clock.advance()
    await clock.waitForSleep(of: .seconds(5))
    #expect(sent.last?.grid == .init(columns: 86, rows: 12))
    terminal.measure(nil)
    terminal.observe()
    #expect(sent.count == 3)
    #expect(sent.last?.grid == nil)
    #expect(!terminal.wantsControl)
    terminal.reset()
    #expect(terminal.pending == nil && terminal.requested == nil)
  }

  @Test(.timeLimit(.minutes(1))) func onlyThePendingResizeCanConfirmOrFail() async throws {
    let clock = HostTestClock()
    let terminal = MirrorTerminal(clock: clock)
    let lease = UUID()
    var lost = false
    terminal.timedOut = { lost = true }
    terminal.start(lease, canResize: true)
    terminal.measure(.init(columns: 40, rows: 12))
    terminal.control()
    let id = try #require(terminal.pending?.requestID)
    await clock.waitForSleep(of: .seconds(5))
    terminal.refused(.init(error: "SIZE_UNAVAILABLE", subscriptionID: UUID(), requestID: id))
    #expect(terminal.wantsControl && terminal.pending?.requestID == id)
    #expect(!terminal.confirm(.init(subscriptionID: lease, requestID: id, sequence: 2), sequence: 1))
    terminal.refused(.init(error: "SIZE_UNAVAILABLE", subscriptionID: lease, requestID: id))
    #expect(!terminal.wantsControl && terminal.pending == nil)
    #expect(terminal.problem != nil && !lost)
    terminal.control()
    await clock.waitForSleep(of: .seconds(5))
    await clock.advance()
    while !lost && !Task.isCancelled { await Task.yield() }
    #expect(lost)
    terminal.reset()
    #expect(terminal.available == nil && !terminal.wantsControl)
  }
}
