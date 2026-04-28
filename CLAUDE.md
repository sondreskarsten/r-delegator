# CLAUDE.md — Instructions for Claude Code

This file tells Claude Code (the agentic CLI) how to work with this repo.

## Read first

1. `docs/00-spec-overview.md`
2. `docs/01-architecture.md`
3. `docs/02-network-topology.md`
4. `docs/03-tool-contracts.md`
5. `docs/04-build-order.md`

The build is staged across five milestones (M1-M5). Don't skip ahead.
M1 is the round-trip proof; everything depends on it working.

## Environment assumptions

- Linux x86_64.
- IPA Workbench, RStudio Server 2025.09 ("Cucumberleaf Sunflower").
- R 4.4+ with `ellmer`, `mcptools`, tidyverse installed via Nexus.
- Docker daemon reachable; LibreChat compose stack already deployed at
  `~/aistack/compose/`.
- A bridge process at `localhost:9191` accepting bearer `1234`.
- A long-running RStudio container; its ID is dynamic (read at startup).

If any assumption is false, stop and report. Don't try to bootstrap a
missing prerequisite.

## House style

- R code: tidyverse, snake_case, complete standalone functions, no
  comments unless explaining a non-obvious choice. No tryCatch unless
  the spec asks for it (the contract says errors return as
  conversational synthesis — that requires tryCatch in the delegate
  function only).
- Bash: `set -e` for tests, `set +e` for startup scripts (continue past
  failures). Log to a file under `~/admin-scripts/`.
- YAML: 2-space indent, no trailing whitespace.
- Markdown: 80-char soft wrap, no h1 inside files (the filename is the
  h1).

## Don't do

- Don't add a new chat UI. LibreChat is the chat UI.
- Don't store conversation state outside Mongo. LibreChat owns it.
- Don't add authentication beyond what LibreChat already has.
- Don't add streaming inside the contractor's tool calls. Final
  synthesis is fine.
- Don't pull from public package registries during install. Use Nexus.
- Don't write to anywhere outside `~/aistack/workspace/` from the
  contractor.
- Don't add Registrum-specific or Norwegian-data-specific code. The
  user is on-prem at a bank with their own data; this repo is generic.

## Deployment

The repo is meant to be cloned to `~/r-delegator` on the IDE instance.
Then the user (or a startup hook) runs:

```bash
cd ~/r-delegator
bash startup/user-defined-startup.sh
```

That script is idempotent and brings up the whole stack from cold.

## Tests

`tests/m1-roundtrip.sh` is the M1 acceptance test. It must pass before
M2 begins. Each later milestone adds its own test.

## When stuck

Don't speculate. Open a question in the form of a TODO comment in code,
or a paragraph in the relevant doc, and stop. The human will resolve
ambiguity.

## What to build first

Read `docs/04-build-order.md` for milestones. Right now we're at M1.
Reference implementations are in:

- `r-mcp/serve.R` — the MCP server. Ready as written; verify `mcptools`
  API matches the assumed shape (`mcp_server`, `register_tool`,
  `serve_http`). If not, adapt to actual mcptools API and document.
- `skills/contractor-prompt.md` — the inner agent's system prompt.
- `skills/orchestrator-prompt.md` — the LibreChat-side prompt addition.
- `libchat/librechat.yaml` — config that wires the MCP server in.
- `libchat/docker-compose.override.yml` — host.docker.internal mapping.
- `startup/user-defined-startup.sh` — boot sequencing.
- `tests/m1-roundtrip.sh` — acceptance test.

Tasks for M1:

1. Verify mcptools API. Adjust `r-mcp/serve.R` if needed.
2. Verify ellmer's tool-registration API. Adjust if needed.
3. Confirm LibreChat's MCP support actually advertises tools to the
   model on this version. Some LibreChat versions need explicit endpoint
   config to enable MCP.
4. Test M1 round-trip locally on the actual IDE.
5. Iterate on prompts until a 30-message conversation reliably triggers
   delegations only when needed (not for "hello", not for "what's AUC",
   yes for "summarize my dataframe").

Do M1 fully before M2.
