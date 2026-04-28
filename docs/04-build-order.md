# 04 — Build Order

Five milestones. Each is verifiable end-to-end before moving on.

## M1: Round-trip proof (1 day)

Smallest possible vertical slice.

- R MCP server in `r-mcp/serve.R`.
- One tool: `delegate_to_r(intent)`.
- Inside the tool: an ellmer agent with one inner tool `run_code(code)`.
- ellmer points at the bridge.
- Contractor system prompt: 5 lines. "You are an R agent. Use run_code to
  answer the intent. Return a short summary."
- LibreChat `librechat.yaml` registers the MCP server.
- LibreChat compose has `extra_hosts` for `host.docker.internal`.

**Verification:** Open LibreChat in browser. Type "list everything in my
R global environment." Watch the delegation card appear, see the
contractor call run_code with `ls()`, get a synthesis back. Reply renders
in chat.

If this works, the architecture is real.

If it doesn't, debug exactly here before adding anything.

## M2: Real tools (1-2 days)

Expand the contractor's tool list to the v0 set:

- `run_code` (already there)
- `inspect_var(name)`
- `list_files(path)`
- `save_artifact(content, kind)`
- `read_file(path)`

Adapt the databot system prompt verbatim from `jcheng5/databot`. Add
bank-specific guardrails (no network, no writes outside workspace).

**Verification:** Type "make a histogram of mtcars$mpg." Contractor
should run `ggplot()`, save via `save_artifact`, return synthesis with
workspace URL. Workspace pane (still missing in M2 — gets a stub) shows
the artifact path.

## M3: Workspace pane (2 days)

This is a new piece, not a migration of existing.

A small Shiny app on port 7861. Single route: given a workspace_url,
render the artifact. Tibble → reactable. ggplot → image. htmlwidget →
iframe. String → markdown.

LibreChat's chat is unchanged — but delegation cards now include a
"Open in workspace" button that opens the Shiny URL in a new tab (or
slide-over if LibreChat supports it).

**Verification:** M2 plot now renders inline in the workspace pane when
the user clicks the link.

## M4: Persistence and startup (1 day)

`startup/user-defined-startup.sh` extension that:

- Restarts bridge if dead.
- Restarts R MCP server.
- Restarts workspace Shiny app.
- Brings up LibreChat compose stack.

Idempotent: running twice doesn't double-start.

**Verification:** Restart the IDE instance from `My Products`. Wait 10
minutes. Open browser. LibreChat is up, R MCP is up, delegations work.
Previous chat history is intact.

## M5: Skills, RAG, polish (1-2 days)

- `skills/` directory with reusable prompt fragments the contractor pulls
  in by name (`use_skill("inspect_dataframe")` returns a checklist).
- LibreChat RAG configured against a small corpus of DNB-style docs (the
  IPA documentation files are a natural starting set).
- Memory user_edits in LibreChat: bank-specific things ("the analyst's
  primary data is Norwegian corporate registry data" — *no, we said no
  Registrum specifics — generalize: "the user is a corporate banking
  analyst at DNB, primary data is in their R session").
- Logging: every delegation logged to a JSONL file with intent,
  duration, model, success/failure. Useful for measuring whether the
  agent is actually helpful.

**Verification:** A week of real use. Iterate on synthesis quality, tool
selection, prompt clarity from observed failure modes.

## What NOT to build in v0

- Multi-conversation R session memory. Each delegation is fresh.
- Streaming tool execution. Contractor finishes, then returns. (LibreChat
  shows a spinner during; that's enough.)
- Authentication. Single user, single session.
- Prompt caching across delegations.
- Cost tracking UI. Use bridge-level logging if needed.
- A Posit-Assistant-style sidebar in RStudio. Out of scope.

## When to revisit Design B

Recall: Design A is "MCP server has its own R session." Design B is
"MCP server proxies into the user's RStudio session."

Revisit B if M2-M5 expose persistent friction around "the agent doesn't
see what I just loaded in RStudio." Mitigation in Design A is a
`reload_session()` tool that the agent can call to re-source common data.
If users still report missing data > 3 times/week, switch to B.

## Done definition

The system is "done" when:

1. A user can have a 30-message conversation in LibreChat that touches R
   data, and never feels they should have switched to RStudio.
2. The system survives an instance restart without manual intervention.
3. Failures (bad code, missing data) are conversational, not stack
   traces.
4. The user can show a colleague the system in 5 minutes without
   mentioning "two Claudes."
