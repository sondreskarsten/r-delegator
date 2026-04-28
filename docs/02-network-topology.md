# 02 — Network Topology on IPA Workbench

The IPA Workbench environment has specific networking behavior that
shapes deployment. Read this before writing code that crosses container
boundaries.

## Where things really live

- The "RStudio Server" the user logs into is itself an ECS-managed
  container.
- That container has `/var/run/docker.sock` bind-mounted from the ECS
  host.
- So `docker ps` from inside RStudio's terminal shows the ECS daemon's
  containers — not a daemon-in-daemon. You're a sibling of those
  containers, not a child.
- Containers you spawn from inside RStudio's terminal are **siblings**
  of the RStudio container, sharing the ECS host's daemon and network.

## The asset-path SPA problem (background)

LibreChat is a single-page React app with root-relative asset paths
(`/assets/index.js`). RStudio Workbench's web proxy at
`https://ipa-rstudio.tech.dnb.no/p/<random>/` rewrites the root URL but
*not* asset paths in the HTML body. Asset 404s; page renders blank.

This repo doesn't solve that. The user opens LibreChat one of:
1. Through VSCode IDE on the same Workbench (subdomain port forwarding
   handles SPAs).
2. SSH local-port-forward from laptop: `ssh -L 3080:localhost:3080`.

Document this in the deploy README.

## The `network_mode: container:` trick

By default a sibling container has its own network namespace. Then
`curl localhost:3080` from RStudio's terminal cannot reach LibreChat
because they're in different namespaces.

Solution: put the LibreChat api container into the RStudio container's
namespace.

```yaml
services:
  api:
    network_mode: "container:<rstudio-container-id>"
```

The RStudio container ID is dynamic per boot. Startup script looks it up
and sed-edits the compose file:

```bash
RSTUDIO_CID=$(docker ps --filter name=rstudio-server --format '{{.ID}}' | head -1)
sed -i "s|network_mode:.*\"container:.*\"|network_mode: \"container:$RSTUDIO_CID\"|" librechat.yml
```

Same trick for Mongo, Qdrant, etc — all in the same compose stack.

## Where the bridge and R MCP live

Both run on the **host network namespace** (which == RStudio container's
namespace once the trick above is applied). So:

- From the host (= RStudio terminal) to bridge: `localhost:9191`
- From the host to R MCP: `localhost:7860`
- From a containerized service (LibreChat api) to bridge:
  `host.docker.internal:9191` with `extra_hosts:
  host.docker.internal:host-gateway` in compose.
- From LibreChat api to R MCP SSE: `host.docker.internal:7860/sse`,
  same mechanism.

## Why `host.docker.internal` works here

LibreChat's api container is in a separate network namespace from the
host (it gets the docker bridge network). `extra_hosts:
host.docker.internal:host-gateway` tells docker to inject a
`/etc/hosts` entry pointing at the gateway IP, which routes back to the
host. Standard docker-compose pattern.

## LibreChat's MCP allowlist

LibreChat 0.7.6+ has SSRF protection — connections to internal IPs and
domains are blocked unless explicitly allowed. So `host.docker.internal`
must appear in `mcpSettings.allowedDomains`:

```yaml
mcpSettings:
  allowedDomains:
    - "host.docker.internal"
    - "localhost"
    - "127.0.0.1"
```

Without this, `[MCP][r-delegator] Failed to initialize: Domain ... is
not allowed` shows up in container logs and the dropdown doesn't show
the server.

## Persistence

- `~/` survives instance restart. Repo, R MCP source, LibreChat
  bind-mounts (`~/aistack/compose/data-node/`, `qdrant_data/`,
  `meili_data/`) all live here.
- Loaded Docker images on the ECS host **may** survive (observed once);
  don't rely on it. Re-loading from `*.tar.gz` files is idempotent and
  cheap if needed.
- Container *processes* don't survive. Compose `up -d` recreates from
  the compose file each boot.
- Bridge process (`vqltest`) is on the host. Doesn't survive boot.
  Startup script restarts.
- R MCP process (`Rscript serve.R` under `supergateway`) is on the
  host. Same.

## Startup order

`startup/user-defined-startup.sh` enforces:

1. Wait for Docker daemon (max 60s).
2. Find RStudio container ID, write `/tmp/rstudio_cid`.
3. Bridge: restart if not responding to `/v1/models`.
4. R MCP: restart supergateway if `/sse` not reachable.
5. Workspace Shiny (M3): restart if `:7861` not reachable.
6. LibreChat compose: bring up (sed-edit network_mode first).

Each step logs to `~/admin-scripts/user-defined-startup.log`. Failures
log a warning and the script continues to the next step (so a broken
bridge doesn't block LibreChat from starting and serving the existing
chat history).

## Names and ports

| Component | Port | Network namespace |
|---|---|---|
| LibreChat UI | 3080 | RStudio container's |
| Mongo | 27017 | Same |
| Meilisearch | 7700 | Same |
| LibreChat rag_api | 8000 | Same |
| Qdrant | 6333 | Same |
| Bridge | 9191 | Host (= RStudio container's after trick) |
| R MCP via supergateway | 7860 | Same |
| Workspace Shiny | 7861 | Same |

7860 and 7861 chosen to avoid known IPA service ports. Override via
`R_MCP_PORT` and `WORKSPACE_PORT` env vars if needed.
