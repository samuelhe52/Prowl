# 104 — An interactive iOS terminal in Mirror

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-27 |
| **Related** | [#1317](https://github.com/onevcat/Prowl/issues/1317), [089](../089-mirror-ios-redesign/001-action.md), `docs/remote-mirror-wire.md` |

## Background

Chat covers agent conversations. The existing iOS text reader cannot reproduce a cursor,
a colored selection or a TUI's geometry. A change to the visible width alone leaves the
shell using the Mac's idea of the window size. A terminal in an existing Mac split has
one PTY and one foreground process group. The local user must be able to keep working
after the connection ends.

## Goals

- Display complete Ghostty VT snapshots on a fixed cell grid with color and cursor position.
- Send typing, special keys and chords directly from a software or physical keyboard.
- Keep the Mac grid by default. Let a person opt into real PTY size changes per subscription.
- Adapt to rotation, the keyboard, text size, the local pane and display scale.
- Preserve Chat, history, the old Host fallback, and the existing Mac and Android clients.

## Approach

1. Exercise the live Ghostty surface and shell in `App/Tests/RemoteMirror/MirrorTerminalIntegrationTests.swift`.
   Verify dimensions with `stty size`, including a local resize during Control, and check shell identity.
2. Add a capability to the authenticated Mirror connection. A size request carries the
   current VT subscription ID and a request ID. The Host finds the pane through that
   subscription. Confirm the request with a fresh frame and its sequence.
3. Keep the outer split and scroll wrapper. Constrain the inner surface independently of
   display replicas. Recompute from the outer viewport and current cell metrics on layout.
   End ownership on release, change of representation, takeover, local disconnect,
   connection loss and Host shutdown. A replacement must never publish the old grid.
4. Consume the existing binary VT snapshots on iOS. Each snapshot replaces the screen.
   Use the negotiated terminal modes for direct input. Maintain one outstanding frame.
   Preserve the existing scroll and history paths.
5. Measure the actual iOS viewport in cells. Coalesce intermediate sizes and hold the last
   valid request below four rows. Distinguish requested size from the confirmed dimensions.
   Test the keyboard, landscape and a narrow split in addition to protocol and parser tests.

## Alternatives and decisions

[Rex](https://www.superlogical.com/rex/changelog) follows the controlling client.
[tmux](https://man.archlinux.org/man/tmux.1) also offers smallest-client sizing.
Use the controller's request up to the Mac pane capacity on each axis. A wide phone
in landscape must leave the cursor visible in a narrow Mac split. Report the actual
grid to the phone. Restore the current Mac capacity, even if it changed meanwhile.

Reuse the shell, Ghostty, the existing input path and exclusive subscription. Introducing
a multiplexer would change how every pane starts. The full feature includes direct keys
and VT display in normal builds. The resize probe is the first implementation step.

## Amendments
