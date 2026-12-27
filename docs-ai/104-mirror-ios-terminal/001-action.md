# 104 — An interactive iOS terminal in Mirror

## Timeline

Implementation commit `718bb1eda` covers the three steps below.

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-27 | Resized a live Ghostty PTY inside its Mac split and checked the shell's identity and window size. | `MirrorTerminalIntegrationTests.phoneControlResizesTheSameShellAndRestoresCurrentSplit` |
| 2026-12-27 | Bound control and restoration to the existing exclusive VT subscription. | `MirrorHostTests.sizeFollowsOnlyTheCurrentTerminalLease` |
| 2026-12-27 | Added the fixed grid, direct keyboard input and size control to the iOS pane. | [#1317](https://github.com/onevcat/Prowl/issues/1317), [plan](000-plan.md) |

## Outcome and current state as of 2026-12-27

A VT-capable Host opens Terminal in Observe. Both size modes allow direct input.
Choose Control to let the phone resize the existing process. The text reader
retains the composer, prompt answers and structured keys. Chat keeps its event
stream. A Host with only `text-v1` uses the reader.

- `Mirror/Shared/MirrorTerminalSize.swift` defines the optional `terminal-size-v1`
  capability. The request carries a lease and request ID. A missing grid releases
  control. A fresh binary frame provides the actual size. Its sequence links the
  result to the request even when the pixels and contents stay the same.
- `App/Sources/Features/RemoteMirror/MirrorHost.swift` authorizes changes against
  the current terminal subscription. All exits use the same cleanup path. This
  includes replacement on the same connection. A takeover preflights capture before
  it revokes the previous owner, then discards the old geometry. A release can
  overtake a pending scroll. Both results can reference one fresh frame.
- `App/Sources/Infrastructure/Ghostty/GhosttySurfaceScrollView.swift` keeps the
  split's bounds and positions the inner viewport at its top left.
  `GhosttySurfaceView.swift` uses Ghostty's cell size, padding and backing scale.
  Control constrains the local surface that owns the PTY. Replica sizing remains
  separate. Restoration measures the current split, even after a local resize.
- Under `Mirror/iOS/ProwlMirror-iOS/Features/Terminal/`, `MirrorTerminal.swift`
  coalesces geometry changes for 120 ms and holds the last valid size below
  20 columns or four rows. It closes the lease on an unconfirmed change after
  five seconds. `TerminalPane.swift` measures the space left by the keyboard,
  navigation and keys. The Mac caps each axis separately and iOS shows the result.
- `TerminalSnapshot.swift` decodes Ghostty's complete active screen away from the
  main actor. `TerminalDisplay.swift` draws only the visible region. The client
  acknowledges a frame after decoding. `TerminalKeyboard.swift` and
  `TerminalKey.swift` send committed text, control keys and paste through the
  existing VT input path. The Host briefly samples that pane more often after
  input or a size request. More keys extend the interval without delaying its next tick.

## Deviations from the plan

The initial [089 research](../089-mirror-ios-redesign/001-action.md#open-questions)
suggested embedding libghostty-vt on iOS. Ghostty already interprets the application
stream on the Mac. The pinned fork's `src/terminal/display_snapshot.zig` exports a
complete display with a specific subset of VT controls. The iOS decoder consumes
that format. It does not execute OSC actions or maintain a second scrollback buffer.
The existing plain viewport travels with a live snapshot when the Mac scrolls back.
If the formatter changes, review its output and keyboard modes against the decoder.

[Rex](https://www.superlogical.com/rex/changelog) documents control by one client
and automatic transfer when that client drops. It also describes an iOS keyboard
policy that pans the screen to reduce redraws. Prowl resizes the PTY in Control
when the keyboard changes the usable grid, as requested in #1317.
[tmux](https://man.archlinux.org/man/tmux.1) offers both latest-client and
smallest-client sizing. Prowl's per-axis limit keeps both displays usable when a
landscape phone has more columns than a narrow split.

## Open questions

Full image protocols, exact cursor shapes and every Unicode width variant are outside
the display snapshot guarantee. A physical iPhone with an external keyboard remains
useful for checking keyboard layout and system shortcut handling. See
[the manual](../../docs/remote-mirror.md#interactive-terminal-on-iphone-and-ipad)
and [the wire contract](../../docs/remote-mirror-wire.md#terminal-size-and-direct-input).
