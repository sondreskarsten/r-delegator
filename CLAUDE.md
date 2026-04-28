# CLAUDE.md — Instructions for Claude Code

This file tells Claude Code how to work with this repo.

## Status

M1 + M2 are coded against verified APIs (see "API verification" below).
M3, M4, M5 specs are written; code stubs only.

## Read first

1. `docs/00-spec-overview.md`
2. `docs/01-architecture.md`
3. `docs/02-network-topology.md` — IPA-specific gotchas
4. `docs/03-tool-contracts.md` — exact signatures
5. `docs/04-build-order.md` — milestones

## API verification (done)

The original spec assumed an `mcptools` API like `mcp_server() |>
register_tool() |> serve_http()`. That's wrong. Actual mcptools 0.2.x:

- `mcptools::mcp_server(tools = list(t1, t2))` — blocks the process,
  serves over **stdio only**.
- Requires `MCPTOOLS_CAN_BLOCK_PROCESS=true` env var.
- Tools are `ellmer::tool()` outputs.

To expose stdio MCP servers as SSE (which LibreChat needs for a
remote-style server, since it's containerized and can't easily spawn
host processes), we use **supergateway** (Node.js, npx-installed). It
wraps `Rscript serve.R` and exposes `:7860/sse`.

LibreChat reaches it via `host.docker.internal:7860`, which requires:
1. `extra_hosts: host.docker.internal:host-gateway` in compose
2. `mcpSettings.allowedDomains: [host.docker.internal]` in librechat.yaml

Both are in `libchat/`.

## Environment assumptions

- Linux x86_64.
- IPA Workbench, RStudio Server 2025.09 ("Cucumberleaf Sunflower").
- R 4.4+ with packages installable via Nexus CRAN proxy.
- Node.js + npx on host (for supergateway). If npm/Nexus is restricted,
  we'd ship a pre-built supergateway tarball. v0 assumes npx works.
- Docker daemon reachable (sibling-container model, see
  `docs/02-network-topology.md`).
- LibreChat compose stack already deployed at `~/aistack/compose/`.
- A bridge process on host at `localhost:9191` accepting bearer `1234`.
- Long-running RStudio container; ID is dynamic, looked up at startup.

If any assumption is false, stop and report. Don't bootstrap missing
prerequisites silently.

## House style (R)

- snake_case, tidyverse-flavored.
- Complete standalone functions; no helpers buried in scripts that can't
  be sourced separately.
- No comments unless explaining a non-obvious choice.
- `tryCatch` only where the spec calls for it (the delegate function's
  outer error handler is one such place — failures must surface as
  conversational synthesis, not stack traces to LibreChat).

## House style (everywhere else)

- Bash: `set +e` for startup scripts (continue past failures, log).
  `set -e` for tests.
- YAML: 2-space indent, no trailing whitespace.
- Markdown: 80-char soft wrap.

## Don't do

- Don't add a new chat UI. LibreChat is the chat UI.
- Don't store conversation state outside Mongo. LibreChat owns it.
- Don't add streaming inside contractor tool calls. Final synthesis is
  fine.
- Don't pull from public registries during install. Use Nexus.
- Don't write outside `~/aistack/workspace/` from the contractor.
- Don't add domain-specific code (no Norwegian registry data, no
  Registrum). Repo is generic.

## Deployment

```bash
git clone <repo> ~/r-delegator
Rscript ~/r-delegator/r-mcp/install.R
ln -sf ~/r-delegator/startup/user-defined-startup.sh \
       ~/admin-scripts/user-defined-startup.sh
bash ~/admin-scripts/user-defined-startup.sh
```

The script is idempotent. Run it on every IDE restart (it auto-runs via
the IPA startup hook).

## Testing

```bash
# Automated checks
bash tests/m1-roundtrip.sh
bash tests/m2-tools.sh
bash tests/m3-workspace.sh   # after M3 deploy
bash tests/m4-restart.sh     # requires actual instance restart, manual
bash tests/m5-skills.sh      # after M5 deploy
```

Tests fail loudly. M1 must pass before M2, etc.

## When stuck

Don't speculate. Open a TODO comment in code, or a paragraph in the
relevant doc, and stop. The human resolves ambiguity.

## Where things are

```
docs/                       design + architecture
  00-spec-overview.md
  01-architecture.md
  02-network-topology.md
  03-tool-contracts.md
  04-build-order.md
  05-frontend-design-brief.md
r-mcp/                      Tier 2: the R MCP server
  serve.R                   main entry, blocks on mcp_server()
  install.R                 R deps via CRAN/Nexus
  bootstrap.R               optional data-loading hook
  run-supergateway.sh       wraps stdio in SSE on :7860
libchat/                    Tier 1: LibreChat config
  librechat.yaml            MCP wiring + bridge endpoint
  docker-compose.override.yml  host.docker.internal mapping
skills/                     reusable contractor checklists
  contractor-prompt.md      system prompt for the inner agent
  orchestrator-prompt.md    system prompt for LibreChat-side
  inspect_dataframe.md
  fit_lm.md
  compare_groups.md
workspace/                  M3: Shiny app to render artifacts
  app.R
  run.R
startup/                    boot wiring for IPA
  user-defined-startup.sh
tests/                      acceptance per milestone
```
