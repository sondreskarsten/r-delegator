# r-delegator

A two-tier Claude system for analysts whose data lives in a private R session.

**Tier 1** is LibreChat with Claude Opus 4.6. Persistent chat, memory across
threads, tabs, RAG over uploaded documents. Lives in Docker on the user's IDE
instance.

**Tier 2** is an R-side Claude agent reachable as a single MCP tool from
Tier 1: `delegate_to_r(intent)`. Runs in the user's live R session, writes
and executes R, returns a synthesis. Has its own tool list (`run_code`,
`inspect_var`, etc.) which Tier 1 never sees.

The user types one chat. Behind it, two Claudes coordinate. The orchestrator
holds context and memory; the contractor has session access.

## Status

Spec stage. Built for execution by Claude Code. See `docs/00-spec-overview.md`
to start.

## Where things go

```
docs/         design + architecture (read first)
r-mcp/        the R MCP server (Tier 2 entry point)
libchat/      LibreChat config + compose overrides
skills/       persistent agent skills (databot prompt, helpers)
startup/      IPA Workbench startup script integration
tests/        round-trip tests, smoke tests
```

## Read order for a fresh implementer

1. `docs/00-spec-overview.md` — what this is and isn't
2. `docs/01-architecture.md` — boxes, arrows, network model
3. `docs/02-network-topology.md` — IPA-specific gotchas (sibling containers)
4. `docs/03-tool-contracts.md` — exact tool signatures for both tiers
5. `docs/04-build-order.md` — what to build first, second, last
6. Then the code subdirs.

## Non-goals

- Multi-user. Single analyst on a single IDE instance.
- Cross-instance state. Each IDE instance runs its own stack.
- Live collaboration. Conversations don't sync between users.
- A new chat UI. LibreChat handles all chat rendering.
- Replacing RStudio. The R session is the user's existing RStudio session.
