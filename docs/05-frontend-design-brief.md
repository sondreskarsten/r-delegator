# Frontend Design Brief — r-delegator chat experience

For: chat UI designer (Claude Design or human).

## Context

The system is a banking analyst's AI assistant. They're a corporate
research analyst at DNB. Their data lives in R: large dataframes, model
outputs, plots. The data is on-prem and never leaves the bank's network.

We're using LibreChat (open source) as the chat surface. Underneath, two
Claude instances coordinate: one in LibreChat holding the conversation,
one in the user's R session executing data work. The user sees one
conversation. They never need to know there are two Claudes.

This brief covers the additions to LibreChat's standard UI that make the
two-tier architecture feel like one assistant.

## Three additions to standard LibreChat

### 1. Delegation cards

When the orchestrator Claude calls `delegate_to_r`, a card appears in
the message stream — not above the response, not below, *as part of* the
response sequence. Like LibreChat's existing tool-call UI, but with our
specific content.

States:

- **Pending** (≤2s): spinner + "Asking R agent: <intent, truncated to
  one line>"
- **Running** (2s–60s typical): same as pending plus a streaming list of
  one-liners as the contractor works ("▸ ran str(konkurs_master)", "▸
  inspected first 100 rows", "▸ saved plot to workspace"). Each line is
  faint, monospace, indented. They append in real time.
- **Complete**: pending text becomes "R agent: <intent>" header. The
  trace lines collapse to a "Show details" affordance. Below the header,
  if there's an artifact, a thumbnail (image preview, or table icon, or
  htmlwidget logo) with "Open in workspace".

The orchestrator's reply text appears *after* the delegation card,
flowing naturally. The user reads the card, then the answer.

Failure state: header shows "R agent: <intent> (failed)" in muted red.
Trace expanded by default. The orchestrator's reply explains the
failure conversationally — that's where the user's eye should go after
seeing the card.

Default expanded state for first 5 conversations. Then collapse. The
"Show details" affordance always available.

### 2. Workspace pane

A right-side slide-over pane (40% of viewport on desktop, full-screen on
mobile). Closed by default. Opened when the user clicks "Open in
workspace" on a delegation card.

Inside the pane:

- A tab bar at top. Each tab is one artifact from the conversation,
  labeled by intent (truncated). Most recent on the right.
- Active tab content: the artifact rendered at full size.
  - Tibble → reactable with sort/filter
  - ggplot → image, full width
  - htmlwidget → iframe
  - String → markdown
- A small "x" closes the pane. Tabs persist for the conversation.

The pane doesn't push the chat — it overlays. Chat remains the primary
focus.

### 3. R session indicator

Small pill in the top bar, near the model picker. Shows R session
status:

- Connected: green dot, no text needed (or "R" letter).
- Disconnected: red dot.
- Hovering shows working dir + free memory.

Click expands to a small popover with:
- R MCP server URL
- "Restart R session" button (for power users)
- Last delegation timestamp

Disconnected state is the user's first signal something's wrong before
they get a failed delegation.

## Conversational tone

The user types one prompt. The orchestrator Claude decides whether to
delegate. The user sees: maybe a delegation card, then a response. They
don't see two Claudes. They don't see model names. They don't see prompt
text.

The orchestrator must not say:
- "I'll delegate this to the R agent."
- "Let me ask my R specialist."
- "I'll consult with..."

It can say:
- "Let me check your data."
- "Looking at konkurs_master..." (while the card is pending)
- After: "Your konkurs_master has 159K rows..." (lead with finding)

The delegation card is the visual cue that something happened. The text
doesn't need to narrate it.

## Edge cases

- **No delegation needed**: orchestrator answers directly, no card,
  normal LibreChat reply. The card only appears when delegate_to_r was
  actually called.

- **Multi-step task**: orchestrator may call delegate_to_r several times
  in one user turn (e.g., "show me X then fit a model on it" might be
  two delegations). Each gets its own card, in order.

- **Long-running delegations**: 30+ seconds. The card stays in pending
  state with active trace lines. No timeout shown. If it really exceeds
  60s, show a "still working..." footer in the card.

- **Conversation switch mid-delegation**: forbidden by LibreChat's
  current architecture. Don't worry about it.

## What to skip

- A model picker per delegation. Not user-facing.
- An "approve this delegation" button. Auto-execute.
- Visible R code in the chat (unless the user explicitly asked for
  code). Code lives in the trace (collapsed) and in the artifact.
- A notification system. The card is the notification.
- Theme/customization options. v0 inherits LibreChat's defaults.

## Open questions for the designer

1. Delegation card visual: is it a card-with-border, an indented quote
   block, a different background color? LibreChat's existing tool-call
   styling is the reference; match it or improve on it?

2. Workspace pane vs. inline rendering: should we instead render small
   tibbles/plots inline in chat (like Claude.ai artifacts), reserving
   the pane for "I want this big"? Inline + pane is the Claude.ai
   pattern. Worth considering.

3. Trace verbosity: one line per tool call is the spec. Should certain
   calls be hidden (e.g., `inspect_var` is internal noise)? Or is
   maximum transparency the value?

4. R session indicator: do we want it, or is it overkill for a single-
   user, single-session system? Counter: the user *will* hit the
   restart-IDE failure mode and need to know.

5. Mobile: is this expected to be used on mobile at all? The workspace
   pane on mobile is awkward; maybe we degrade to "open artifact in new
   tab" on small screens.

## What the designer gets from us

- LibreChat's source tree (we can point to the React components).
- The exact tool I/O contracts (`docs/03-tool-contracts.md`).
- The orchestrator's behavioral rules (`skills/orchestrator-prompt.md`).
- An on-prem instance to test against (eventually).

## What we need from the designer

- Mockups of the three additions in LibreChat's existing visual
  language.
- Decisions on the open questions above.
- Either: implementation (React components against LibreChat's
  codebase), or specification detailed enough for our team to implement.
