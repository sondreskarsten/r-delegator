# 00 — Spec Overview

## What we're building

A LibreChat instance that knows how to delegate R-specific tasks to a
second Claude agent running inside the user's live R session.

## Why two Claudes

The orchestrator Claude (Tier 1) holds the conversation. It has memory
across threads, RAG over the user's uploaded docs, model-picker access to
~20 LLMs through the corporate bridge. It does not have access to the
user's R session and never will. Sending an R object to LibreChat would
mean copying it through Mongo, the bridge, and back — wasteful for a 1M-row
tibble, impossible for a model fit.

The contractor Claude (Tier 2) runs inside R via `ellmer`. It sees the
session: variables, packages, file paths, plot history. It can run code
and read the result before deciding the next step. It has narrow tools and
no memory of past conversations — every delegation is a fresh agent.

The orchestrator delegates intent ("what's the bankruptcy rate by sector
in 2024"). The contractor decides how to fulfill it (which dataframe,
which group_by, which output shape). The contractor returns a synthesis
plus optionally an artifact. The orchestrator integrates the synthesis
and continues the conversation.

## What success looks like at the smallest slice

User types in LibreChat: "How many objects are in my R global environment
right now?"

Orchestrator Claude calls `delegate_to_r(intent = "list everything in the R
global environment and report how many objects there are")`.

Contractor Claude in the user's R session calls `run_code("ls()")`. Reads
the result (a character vector). Calls `run_code("length(ls())")`. Returns
a synthesis: "Your global environment has 47 objects: konkurs_master,
unified_ledger, ..." (truncated as needed).

Orchestrator integrates: "You have 47 objects in your environment. The
biggest by name relevance look like konkurs_master and unified_ledger —
want me to dig into either?"

That round-trip is the proof. Everything after is more tools, better
synthesis, persistence.

## What the user does not see

- Two Claude calls per delegation.
- The contractor's tool list.
- Which model the contractor used.
- The contractor's intermediate code or output (unless they expand the
  delegation card).

## What the user does see

- One conversation.
- A delegation card in the message flow showing the intent and a streaming
  log of contractor activity.
- The orchestrator's final response, which references the delegation by
  result, not by mechanism.
- A "Workspace" pane (right side) for tibbles, plots, htmlwidgets that
  don't fit in chat.

## The corporate bridge

Both Claudes call `claude-opus-4.6` through `http://host.docker.internal:9191/v1`
(the orchestrator) or `http://localhost:9191/v1` (the contractor, since
it's in the host network namespace). Bearer token: `1234`. Same bridge,
different network paths.

The bridge serves ~20 models. Tier 2's model is configurable per
delegation — Tier 1 can pass `model = "claude-sonnet-4.6"` to use a
cheaper specialist for routine R work. Default to `claude-opus-4.6`.

## What lives where

| Component | Where it lives | Persists across IPA restart? |
|---|---|---|
| LibreChat containers | Docker on the IDE host | No — restart by user-defined-startup.sh |
| MongoDB chat data | Bind mount under `~/aistack/compose/data-node/` | Yes |
| Qdrant RAG vectors | Bind mount under `~/aistack/compose/qdrant_data/` | Yes |
| Bridge process | Wherever the user originally started it (`~/vqltest/`) | No — restart by startup script |
| R MCP server | A long-running R process started at IDE login | No — restart by startup script |
| User's R session | RStudio Server | RStudio handles |

## Non-goals (worth restating)

- We are not building a chat UI. LibreChat does that.
- We are not building memory infrastructure. LibreChat's Mongo is the
  conversation store; future memory layer (Mem0 or similar) is a separate
  project.
- We are not replacing RStudio. The R session being agent-driven is still
  the user's editing environment.
- We are not handling multi-user. One analyst per IDE instance.
- We are not solving the LibreChat browser-rendering problem in this repo.
  That's a deployment concern; assume it works (VSCode port forward, SSH
  tunnel, or proxy fix).
