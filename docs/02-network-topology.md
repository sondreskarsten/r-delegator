# 02 — Network Topology on IPA Workbench

The IPA Workbench environment has specific networking behavior that
shapes deployment. Read this before writing any code.

## What's true on IPA

- The "RStudio Server" the user sees is itself an ECS-managed container.
- That container has `/var/run/docker.sock` mounted from the ECS host.
- So when you run `docker ps` inside RStudio's terminal, you see ECS
  agent containers (`amazon-ecs-pause`, `amazon-ecs-agent`, the RStudio
  container itself). The Docker daemon is the ECS host's daemon, not a
  daemon-in-daemon.
- Containers you create from RStudio's terminal are **siblings** of the
  RStudio container, not children of it.
- They share the ECS host's networking, but each container has its own
  network namespace by default.

## The asset-path SPA problem

LibreChat runs in a sibling container, publishes port 3080. From
RStudio's terminal: `curl http://localhost:3080` returns 200 only if the
LibreChat container is in the same network namespace as the RStudio
container's network namespace.

By default they're not. So we use:

```yaml
services:
  api:
    network_mode: "container:<rstudio-container-id>"
```

This puts the LibreChat api container into the RStudio container's
network namespace. Now `localhost:3080` from RStudio's terminal reaches
LibreChat. Same trick for Mongo, Qdrant, etc.

The RStudio container ID is dynamic. The startup script must look it up:

```bash
RSTUDIO_CID=$(docker ps --filter name=rstudio-server --format '{{.ID}}' | head -1)
```

And templating the compose file's `network_mode` line at boot.

## The browser problem

RStudio Workbench exposes its viewer pane via a path-prefix proxy:
`https://ipa-rstudio.tech.dnb.no/p/<random-id>/`. LibreChat is a SPA
with root-relative asset paths (`/assets/index.js`). The proxy doesn't
rewrite asset paths. Result: HTML loads, JS 404s, page is blank.

This repo doesn't solve that. The user has to choose one of:

1. Open LibreChat from VSCode IDE on the same Workbench (subdomain-style
   port forwarding handles SPAs).
2. SSH local-port-forward from their laptop: `ssh -L 3080:localhost:3080`.
3. Rebuild LibreChat with `BASE_PATH=/p/<id>/` in Vite (impractical).

Document recommends option 1 or 2.

## The bridge

A separate process the user runs (named `vqltest`, lives in `~/vqltest/`)
serves an OpenAI-compatible API at `http://localhost:9191/v1`. Bearer
token: `1234`. Routes to ~20 models via the corporate
`copilot-proxy.dnb.ghe.com` endpoint.

The bridge is in the host network namespace (or RStudio's, it's the
same after the trick above). So:

- From the R MCP server (host namespace): `http://localhost:9191/v1`.
- From inside a LibreChat container: `http://host.docker.internal:9191/v1`,
  with `extra_hosts: host.docker.internal:host-gateway` in compose.

Bridge dies on instance restart. Startup script restarts it.

## Persistent vs ephemeral

- `~/` survives instance restart. Anything else does not.
- Loaded Docker images on the ECS host **may** survive (they did across
  one observed restart). Don't rely on it. Re-loading from tar.gz files
  on first boot is idempotent and cheap.
- Docker daemon state itself: container metadata may be wiped. Compose
  is the source of truth — `docker compose up -d` recreates containers
  from the compose file.

## Startup ordering

On instance boot (handled by `~/admin-scripts/user-defined-startup.sh`):

1. Wait for Docker daemon ready (`docker info` returns).
2. Find RStudio container ID, write to `/tmp/rstudio_cid` for compose.
3. Start the bridge (`nohup bash ~/vqltest/start-bridge.sh &`).
4. Wait for bridge ready (`curl localhost:9191/v1/models`).
5. Start R MCP server (`nohup Rscript ~/r-delegator/r-mcp/serve.R &`).
6. Wait for MCP ready (`curl localhost:7860/health`).
7. `docker compose up -d` for LibreChat stack (which references RStudio
   container ID for network_mode).
8. Done. User can open browser.

If any step fails, log to `~/admin-scripts/user-defined-startup.log` and
continue. The user can inspect the log.

## Names and ports

| Component | Port | Where it binds |
|---|---|---|
| LibreChat UI | 3080 | RStudio container's network namespace |
| LibreChat Mongo | 27017 | Same |
| LibreChat Meilisearch | 7700 | Same |
| LibreChat rag_api | 8000 | Same |
| Qdrant | 6333 | Same |
| Bridge | 9191 | Host network namespace = RStudio's |
| R MCP server | 7860 | Same |

Port 7860 chosen to avoid clashing with anything on IPA. Configurable
via env var `R_MCP_PORT` if needed.
