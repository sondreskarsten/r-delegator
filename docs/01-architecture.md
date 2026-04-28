# 01 — Architecture

## Box diagram

```
┌──────────────────────────────────────────────────────────────────┐
│ User's browser                                                    │
│   LibreChat web UI at http://localhost:3080                       │
└────────────────────────────┬──────────────────────────────────────┘
                             │ HTTP/SSE
                             ▼
┌──────────────────────────────────────────────────────────────────┐
│ Docker network (LibreChat compose stack)                          │
│                                                                   │
│  ┌─────────────────────┐    ┌──────────────────┐                 │
│  │ librechat-api       │    │ rag_api          │                 │
│  │ (Node.js, port 3080)│◄───┤ (Python)         │                 │
│  │                     │    └────────┬─────────┘                 │
│  │ Tier 1: orchestrator│             │                            │
│  │ Claude Opus 4.6     │             ▼                            │
│  └──┬──────┬───────┬───┘    ┌──────────────────┐                 │
│     │      │       │        │ qdrant           │                 │
│     │      │       │        │ (vector store)   │                 │
│     │      ▼       ▼        └──────────────────┘                 │
│     │   ┌─────┐ ┌──────┐                                          │
│     │   │mongo│ │meili │                                          │
│     │   └─────┘ └──────┘                                          │
└─────┼─────────────────────────────────────────────────────────────┘
      │ MCP over HTTP/SSE
      │ via host.docker.internal:7860
      ▼
┌──────────────────────────────────────────────────────────────────┐
│ Host network namespace (the RStudio container)                   │
│                                                                   │
│  ┌──────────────────────┐                                        │
│  │ R MCP server         │                                        │
│  │ (port 7860)          │                                        │
│  │                      │                                        │
│  │ tool: delegate_to_r  │                                        │
│  └──────────┬───────────┘                                        │
│             │ in-process                                          │
│             ▼                                                     │
│  ┌──────────────────────┐    ┌──────────────────────┐           │
│  │ Contractor agent     │    │ User's R session     │           │
│  │ (ellmer + databot    │◄───┤ (RStudio Server)     │           │
│  │  prompt)             │    │                      │           │
│  │                      │    │ konkurs_master,      │           │
│  │ tools:               │    │ unified_ledger, etc. │           │
│  │   run_code           │    │                      │           │
│  │   inspect_var        │    └──────────────────────┘           │
│  │   list_files         │                                        │
│  │   ...                │                                        │
│  └──────────┬───────────┘                                        │
│             │ HTTP                                                │
│             ▼                                                     │
│  ┌──────────────────────┐                                        │
│  │ Bridge (vqltest)     │                                        │
│  │ localhost:9191       │                                        │
│  └──────────┬───────────┘                                        │
└─────────────┼────────────────────────────────────────────────────┘
              │ HTTPS
              ▼
       copilot-proxy.dnb.ghe.com
              │
              ▼
       ~20 models incl. claude-opus-4.6
```

## Tiers and their responsibilities

### Tier 1: Orchestrator (LibreChat)

- Owns the conversation thread.
- Owns persistent memory (Mongo).
- Owns RAG over uploaded documents (Qdrant via rag_api).
- Has one custom tool: `delegate_to_r`. (Plus any other MCP tools wired in
  later — github-mcp-server, etc.)
- Decides when an R-side task is needed.
- Composes the user-facing reply from the contractor's synthesis.

### Tier 2: Contractor (R MCP server)

- Stateless across delegations. Each `delegate_to_r` call spawns a fresh
  ellmer chat session.
- Has session access to the user's R global environment via the
  in-process tools.
- Runs an internal agent loop (ellmer's tool-calling loop) until it
  decides the task is done.
- Returns: a text synthesis (string) and optionally an artifact reference
  (path or workspace URL).

## The delegation contract

Tier 1 calls Tier 2 with:
```json
{
  "intent": "string, plain language description of what to find out",
  "context_hints": "string, optional. things Tier 1 thinks Tier 2 should know",
  "model": "string, optional. defaults to claude-opus-4.6"
}
```

Tier 2 returns:
```json
{
  "synthesis": "string, 50-500 words summarizing the work and findings",
  "artifact": {
    "kind": "table | plot | html | none",
    "path": "string, filesystem path to the artifact, if any",
    "workspace_url": "string, a URL the workspace pane can render"
  },
  "trace": "string, one line per tool call the contractor made, for the delegation card"
}
```

The orchestrator never sees individual tool calls. It sees `synthesis`
(uses for chat reply), `trace` (renders inside the delegation card), and
`artifact` (renders thumbnail in card, opens in workspace).

## State

### Conversation state — Mongo
LibreChat handles. We don't write code for this.

### R session state — RStudio's R process
The contractor connects to a long-running R process. Two designs are
possible:

**Design A (chosen): MCP server hosts its own R session.**
The R MCP server is itself an `Rscript` process. It loads the user's
common data on startup (or lazily). User commands in RStudio happen in a
*different* R process. Pros: simple, isolated, restart-safe. Cons: data
loaded in RStudio isn't visible to the contractor.

**Design B: MCP server proxies into the RStudio R session.**
Use `callr` or a socket to forward `run_code` calls to the user's
interactive RStudio session. Pros: one R session, contractor sees what
user sees. Cons: complicated, brittle, RStudio API isn't designed for this.

We start with A. If users hit "the agent doesn't see my objects" friction
often enough, we revisit B.

A consequence: the MCP server has a startup script that loads the
analyst's standard data sources into its session at boot. This is
configurable per analyst — see `r-mcp/startup-r.R`.

### Artifact state — filesystem
Artifacts are saved to `~/aistack/workspace/<conversation_id>/<turn_id>/`.
The workspace pane reads from there. Cleanup is manual / cron.

## Model routing

Bridge serves multiple models. Both tiers default to `claude-opus-4.6`
but can be configured:

- LibreChat: `OPENAI_DEFAULT_MODEL=claude-opus-4.6` in `.env`. User can
  switch via the model picker.
- Contractor: model is a parameter to `delegate_to_r`. Tier 1 chooses.
  Defaults to whatever Tier 1 itself is using, unless the orchestrator
  has reason to route differently (e.g. "this is a heavy data task, use
  sonnet to save tokens").

Tier 1's system prompt should include a hint: "When delegating to R, use
the same model unless the task is large and routine, in which case use
claude-sonnet-4.6."

## Why not MCP from the user's interactive R session

Considered: have the user's RStudio session host the MCP server, so the
contractor *is* their session. Rejected because:

1. RStudio's R process can be busy with the user's own code; MCP requests
   would block.
2. R's single-threaded execution means the user's session can't both edit
   data and serve MCP requests safely.
3. Restarting R (which users do often) would kill the MCP server.

A separate Rscript process keeps the agent independent of the user's
work pattern.
