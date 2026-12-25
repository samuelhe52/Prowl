# 087.004 — Oh My Pi conversations

## Context

Mirror offered only Terminal for Oh My Pi panes (#1320), although the Mac already knew their
session and their OSC 7501 status. `conversation-v1` does not depend on the agent, so the
wire did not change.

## Change

- `OMPConversationAdapter` maps the session JSONL to events: public text, tool calls with
  bounded output, and the diff that `edit` reports. A search is titled with its pattern or
  query. Thinking, provider data and other tool arguments stay on the Mac. A prompt that OMP
  attributes to an agent has the origin `automation`. A `/skill:` prompt shows as typed,
  without the skill's instructions.
- `MirrorConversationAdapters.transcriptURL(for:)` treats a `.recentFile` session as pending
  for OMP. Before its first turn an OMP pane has no transcript, and the only recent file can
  belong to another pane, even in another directory. The roster and the feed share this rule.
- OMP's `/clear` writes a `reset_boundary` to the same file. `MirrorTranscriptPipeline` now
  starts a new log segment there, as it does when a transcript is replaced.
- iOS opens a new OMP session in Chat (`PaneView.startsInChat`), with the same wait and
  Terminal fallback as Claude Code and Codex.
- Push previews stay limited to Claude Code and Codex (`MirrorPushSummary.lastReply`).

## Current state

- The screen menu parser has no OMP support; its questions and approvals need Terminal.
- After a rewind, Chat still shows the messages of the abandoned branch.

## Refs

Issue: #1320. Tests: `App/Tests/RemoteMirror/OMPConversationAdapterTests.swift`,
`MirrorConversationFeedTests.swift`, `MirrorHostConversationTests.swift`.
