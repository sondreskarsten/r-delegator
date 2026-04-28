# 04 — Build Order

Five milestones. M1-M5 are delivered as code in this repo; what remains
is on-IPA verification (which only the operator can do).

## M1: Round-trip proof — DELIVERED

Code:
- `r-mcp/serve.R` — MCP server with `delegate_to_r` tool wrapping an
  ellmer chat that calls the bridge.
- `libchat/librechat.yaml` — wires `r-delegator` MCP server.
- `libchat/docker-compose.override.yml` — host.docker.internal mapping.

Test:
- `tests/m1-roundtrip.sh` — bridge alive, MCP SSE alive, LibreChat sees
  the server.
- `tests/m1-roundtrip.R` — in-process round-trip without LibreChat
  (proves the R-side wiring is correct independent of the chat surface).

Manual verification: open LibreChat, ask "list objects in my R session,"
confirm a delegation card appears and a synthesis comes back.

## M2: Real tools — DELIVERED

Code (in `r-mcp/serve.R`):
- `run_code` — eval R, capture stdout/stderr, truncate
- `inspect_var` — class/dim/columns/head
- `list_session_objects` — `ls()` with classes
- `list_files` — directory listing, home-restricted
- `read_file` — text file read, home-restricted, truncated
- `save_artifact` — persist plot/tibble/htmlwidget to workspace
- `read_skill` — pull a markdown skill from `skills/`

Test:
- `tests/m2-tools.sh` — exercises each tool's impl directly.

Skills:
- `skills/contractor-prompt.md` — full system prompt for inner agent
- `skills/inspect_dataframe.md`, `fit_lm.md`, `compare_groups.md` —
  three reusable EDA/modeling checklists.

Manual verification: ask "make a histogram of mtcars$mpg," confirm
contractor saves an artifact and synthesis links to the workspace URL.

## M3: Workspace pane — DELIVERED

Code:
- `workspace/app.R` — Shiny app, port 7861. Sidebar with conversation
  picker; per-turn artifact list; dispatch by file extension to image /
  reactable / iframe / pre.
- `workspace/run.R` — launches the app on `0.0.0.0:7861`.
- `workspace/install.R` — Shiny + bslib + reactable + DT.
- Deep-linking via `?conv=X&turn=Y&name=Z` URL params (the contractor's
  `save_artifact` returns URLs in this shape).

Test:
- `tests/m3-workspace.sh` — checks process alive, polling discovery
  works, UI renders.

Manual verification: trigger a delegation that saves an artifact, click
the URL in the synthesis, confirm it renders in the workspace pane.

## M4: Persistence and startup — DELIVERED

Code:
- `startup/user-defined-startup.sh` — idempotent boot:
  1. wait for Docker
  2. find RStudio container ID
  3. restart bridge if dead
  4. restart R MCP supergateway if dead
  5. restart workspace Shiny if dead
  6. compose up -d for LibreChat

Test:
- `tests/m4-restart.sh` — soft restart (kill all + run startup) plus
  Mongo conversation count comparison to verify persistence.

Manual verification: actual IPA "My Products" instance restart, wait
10 minutes, confirm services come back without intervention and
conversation history is intact.

## M5: Skills, RAG-light, polish — DELIVERED

Code:
- `skills/orchestrator-prompt.md` — for LibreChat's modelSpecs system
  prompt. Defines when to delegate, how to phrase intent, how to
  reference skills by name.
- `skills/timeseries_check.md`, `missingness_audit.md` — two more
  contractor checklists for common time-series and data-quality work.
- `r-mcp/serve.R` — trace logging to `r-mcp/trace.jsonl` on every
  delegation: timestamp, model, duration, tool call count, artifact
  flag.
- `r-mcp/analyze_traces.R` — text or HTML dashboard from the trace log.
  Run with `Rscript r-mcp/analyze_traces.R [--html out.html]`.

Test:
- `tests/m5-skills.sh` — verifies all declared skills exist, are
  loadable, orchestrator prompt mentions them, trace JSONL is parseable.

Manual verification: use LibreChat for a week, then run
`analyze_traces.R --html` to see usage patterns.

## Explicit non-goals (still)

- Multi-conversation R session memory. Each delegation is a fresh
  contractor agent.
- Streaming of tool execution into the chat — final synthesis arrives
  whole.
- Multi-user authentication.
- Heavy RAG (Mem0, Qdrant cross-conversation memory). M5 is light:
  skills are checklists, not vector retrieval. M6 candidate.
- Cost UI. Use trace log analysis.
- A Posit-Assistant-style sidebar in RStudio. Out of scope.

## When to revisit Design B

Recall: Design A is "MCP server hosts its own R session." Design B is
"MCP server proxies into the user's RStudio session."

Revisit B if M2-M5 expose persistent friction around "the agent doesn't
see what I just loaded in RStudio." Mitigation in Design A is the
`bootstrap.R` mechanism — pre-load common datasets at server startup —
plus the agent's ability to call `run_code('source(<path>)')`. If users
report "the agent can't see my data" > 3 times/week after M5 is in
production, switch to B.

## Done definition

The system is "done" when:

1. A user can have a 30-message conversation in LibreChat that touches R
   data, and never feels they should have switched to RStudio.
2. The system survives an instance restart without manual intervention.
3. Failures (bad code, missing data) are conversational, not stack
   traces.
4. The user can show a colleague the system in 5 minutes without
   mentioning "two Claudes."

All four are subject to operator verification. The code is in place;
the next step is running it on IPA and iterating on what falls over.
