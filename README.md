# r-delegator

A two-tier Claude system for analysts whose data lives in a private R
session.

**Tier 1** is LibreChat with Claude Opus 4.6 (or any model on the
corporate bridge). Persistent conversation, memory across threads, tabs,
RAG over uploaded documents. Lives in Docker on the user's IDE
instance.

**Tier 2** is an R-side Claude agent reachable as a single MCP tool from
Tier 1: `delegate_to_r(intent)`. Runs in a long-running Rscript process,
writes and executes R against `.agent_env`, returns a synthesis. Has
its own tool list (`run_code`, `inspect_var`, `save_artifact`, etc.)
which Tier 1 never sees.

The user types one chat. Behind it, two Claudes coordinate. The
orchestrator holds context and memory; the contractor has session
access.

## Status

M1-M5 reference code complete. Pending verification on IPA Workbench
(no IPA access from spec author). See `docs/04-build-order.md` for
status per milestone.

## Where things go

```
docs/         design + architecture (read first)
r-mcp/        Tier 2: the R MCP server
libchat/      Tier 1: LibreChat config + compose overrides
skills/       reusable prompts and contractor checklists
workspace/    M3: Shiny app rendering artifacts on :7861
startup/      IPA Workbench startup hook
tests/        round-trip + acceptance tests per milestone
```

## Read order for a fresh implementer

1. `docs/00-spec-overview.md` — what this is and isn't
2. `docs/01-architecture.md` — boxes, arrows, network model
3. `docs/02-network-topology.md` — IPA-specific gotchas (sibling
   containers, host.docker.internal, allowed domains)
4. `docs/03-tool-contracts.md` — exact tool signatures
5. `docs/04-build-order.md` — what's done, what's next
6. `docs/05-frontend-design-brief.md` — for chat UI designer
7. `CLAUDE.md` — instructions for Claude Code
8. Then code

## Quick deploy on IPA

```bash
# clone
git clone <repo-url> ~/r-delegator
cd ~/r-delegator

# install R deps via Nexus
Rscript r-mcp/install.R
Rscript workspace/install.R

# wire startup hook
mkdir -p ~/admin-scripts
ln -sf ~/r-delegator/startup/user-defined-startup.sh \
       ~/admin-scripts/user-defined-startup.sh

# bring everything up
bash ~/admin-scripts/user-defined-startup.sh

# verify
bash tests/m1-roundtrip.sh
bash tests/m2-tools.sh
bash tests/m3-workspace.sh
bash tests/m5-skills.sh
# m4 requires a real instance restart
```

## Open in browser

Because LibreChat is a SPA with root-relative asset paths and RStudio's
`/p/<id>/` proxy doesn't rewrite them:

- Use VSCode IDE on the same Workbench (subdomain port forwarding works
  for SPAs), OR
- SSH local-port-forward from your laptop:
  `ssh -L 3080:localhost:3080 <user>@<workbench-host>`
- Then open `http://localhost:3080`

The workspace pane runs separately on port 7861. Same forwarding
choice.

## Non-goals

- Multi-user. Single analyst on a single IDE instance.
- Cross-instance state. Each IDE instance runs its own stack.
- Live collaboration. Conversations don't sync between users.
- A new chat UI. LibreChat handles all chat rendering.
- Replacing RStudio. The R session is a separate Rscript process.
- Solving LibreChat's SPA-asset-path issue. Use VSCode/SSH.
