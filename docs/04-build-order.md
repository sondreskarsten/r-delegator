# 04 — Build Order

Five milestones. M1-M5 all have reference code and acceptance tests in
this repo. Status as of this writing:

| Milestone | Code | Test | Manual verification |
|---|---|---|---|
| M1 — round-trip | ✓ | ✓ | pending IPA deploy |
| M2 — full tools | ✓ | ✓ | pending |
| M3 — workspace | ✓ | ✓ | pending |
| M4 — restart | ✓ | ✓ | pending hard restart |
| M5 — skills + trace | ✓ | ✓ | pending |

What "code ✓" means: the file compiles and follows the documented APIs
of the upstream packages as of search time. What "code ✓" does not
mean: it has been run on IPA. Verification on IPA is the human's
remaining step.

## M1: Round-trip

Smallest possible vertical slice.

- `r-mcp/serve.R` — MCP server with `delegate_to_r` tool.
- `r-mcp/run-supergateway.sh` — wraps stdio in SSE on :7860.
- `libchat/librechat.yaml` — registers the MCP server, sets
  `mcpSettings.allowedDomains`.
- `libchat/docker-compose.override.yml` — `host.docker.internal`
  mapping.
- `skills/contractor-prompt.md` — minimal contractor system prompt.

Tests:
- `tests/m1-roundtrip.R` — in-process: spawns serve.R as subprocess,
  connects via mcptools client, simulates orchestrator with ellmer.
  No LibreChat or supergateway needed.
- `tests/m1-roundtrip.sh` — full stack: hits live LibreChat API.

## M2: Real tools

Expanded contractor toolkit.

- run_code, inspect_var, list_session_objects, list_files, read_file,
  save_artifact, read_skill — all in serve.R.
- `skills/inspect_dataframe.md`, `skills/fit_lm.md`,
  `skills/compare_groups.md` — initial skill library.
- `skills/contractor-prompt.md` updated to advertise all tools and
  skills.

Test: `tests/m2-tools.sh` exercises each impl directly.

## M3: Workspace pane

Separate Shiny process renders artifacts.

- `workspace/app.R` — Shiny UI: conversation dropdown, artifact list,
  artifact viewer with renderer dispatch (png, csv, html, txt).
- `workspace/run.R` — entry point. Listens on 0.0.0.0:7861.
- `workspace/install.R` — deps (shiny, bslib, reactable, DT).
- `startup/user-defined-startup.sh` — auto-starts on boot.

File-system polling at 5s. No IPC with the MCP server.

Test: `tests/m3-workspace.sh` seeds an artifact and verifies UI loads.

## M4: Persistence + restart

The startup script (already written for M1) is verified to be
idempotent and to bring up the whole stack from cold.

- `startup/user-defined-startup.sh` — finds RStudio container ID,
  restarts bridge / R MCP / workspace / LibreChat compose stack as
  needed. Logs to `~/admin-scripts/user-defined-startup.log`.

Test: `tests/m4-restart.sh` — soft restart (kill + restart) automated;
hard restart (IPA "My Products" reboot) manual.

## M5: Skills, trace, polish

- `skills/orchestrator-prompt.md` — full LibreChat orchestrator system
  prompt. Mentions skills by name, sets routing rules.
- `skills/timeseries_check.md`, `skills/missingness_audit.md` — two
  more skills for common patterns.
- `r-mcp/analyze_traces.R` — reads `trace.jsonl` produced by serve.R,
  produces summary or HTML dashboard. Used to evaluate whether the
  system is helpful over time.

Test: `tests/m5-skills.sh` — verifies skills load, prompt is wired,
trace analysis works on seeded data.

## Future (not in this repo)

- **Memory layer.** LibreChat's Mongo holds conversation messages. A
  Mem0-style cross-conversation memory layer (or claude-mem) could be
  added as a separate MCP server alongside r-delegator.
- **Heavier RAG.** `rag_api` + Qdrant in the LibreChat stack handle
  document RAG out of the box if the bridge exposes /v1/embeddings.
  Bring up a small corpus of internal docs as the test.
- **Sandbox the contractor.** Currently `run_code` evaluates anything
  in `.agent_env`. v1 should restrict via a callr session and an
  allowlist.
- **Approve-before-run.** Some delegations (writes, large queries)
  could require user approval. UI work in LibreChat.
- **Skills as code, not markdown.** A skill could be an R function
  that the agent calls, not a markdown checklist. Less prompt token
  overhead.

## Done definition (unchanged)

The system is "done" when:

1. A user can have a 30-message conversation in LibreChat that touches
   R data, and never feels they should switch to RStudio.
2. The system survives an instance restart without intervention.
3. Failures are conversational, not stack traces.
4. The user can show a colleague the system in 5 minutes without
   mentioning "two Claudes."

These are user-experience criteria. Code passing tests is necessary
but not sufficient. Verification is iterative use over a week.
