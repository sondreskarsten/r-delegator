# 03 — Tool Contracts

## Tier 1 → Tier 2: `delegate_to_r`

The single tool the orchestrator Claude in LibreChat sees.

### MCP tool definition (advertised by the R server)

Built via `ellmer::tool()` and passed to `mcptools::mcp_server()`.

```r
ellmer::tool(
  delegate_to_r,
  name = "delegate_to_r",
  description = "Delegate an analysis task to a specialist Claude agent running inside the user's live R session. Use whenever you need to inspect, transform, model, or visualize the user's data. Do not use for general R questions; only when the answer requires the user's actual data.",
  arguments = list(
    intent          = ellmer::type_string("Plain-language description of what to find out or do."),
    context_hints   = ellmer::type_string("Optional. Things the R agent should know but the user did not repeat.", required = FALSE),
    model           = ellmer::type_string("Bridge model. Defaults to claude-opus-4.6.", required = FALSE),
    conversation_id = ellmer::type_string("LibreChat conversation id, used to scope artifacts.", required = FALSE),
    output_dir      = ellmer::type_string("Optional absolute directory for artifacts. Defaults to a tempdir namespaced by run_id.", required = FALSE)
  )
)
```

### Return shape (schema_version = "2")

```json
{
  "schema_version": "2",
  "summary": "string, 50-500 words synthesizing the work and findings",
  "run_id": "uuid for this delegation",
  "exit_code": 0,
  "artifacts": [
    {
      "path": "/abs/path/to/file.png",
      "name": "monthly_trend",
      "kind": "plot",
      "mime_type": "image/png",
      "description": "Monthly trend, 2024 subset",
      "size_bytes": 41244,
      "workspace_url": "http://localhost:7861/?conv=...&turn=...&name=...",
      "content_type": "image",
      "inline_base64": "iVBORw0KGgo..."
    }
  ],
  "trace": ["string, one entry per inner tool call"],
  "token_usage": { "input": 1234, "output": 567, "cache_read": 0 }
}
```

`artifacts` is an empty list when the answer is text-only. Images
≤1 MB carry `inline_base64` (rendered natively by LibreChat); larger
files come back with `content_type = "resource_link"` and a
`uri = "file://..."` instead.

For one release the deprecated aliases `synthesis` (= `summary`) and
`artifact` (= `artifacts[[1]]`) are also returned, so consumers that
haven't migrated yet keep working. Detect the new schema via
`schema_version`.

### Failure shape

```json
{
  "schema_version": "2",
  "summary": "I couldn't complete this. The R session doesn't have an object called `kunngjoring`. Did you mean `kunngjoring_inventory`?",
  "run_id": "...",
  "exit_code": 1,
  "artifacts": [],
  "trace": ["listed session objects (47 found, none matching)", "tried exists('kunngjoring') → FALSE"],
  "token_usage": { "input": 0, "output": 0, "cache_read": 0 }
}
```

Errors are conversational. The orchestrator gets a useful answer.

## Tier 2 inner tools (contractor uses these)

Defined as `ellmer::tool()` objects, passed to the agent via
`agent$set_tools()`. Not visible to Tier 1.

### `run_code(code: string) -> string`

Evaluate R in `.agent_env`. Captures stdout + stderr + last-expression
print. Truncates at 4000 chars.

### `inspect_var(name: string) -> string`

Structured summary of a named object: class, type, dim, columns, head.
Faster than `run_code(str(x))` for the common case.

### `list_session_objects() -> string`

`ls()` on `.agent_env`, with class of each object.

### `list_files(path: string = "~") -> string`

Wraps `list.files()`. Restricted to home dir. Refuses paths outside.

### `read_file(path: string) -> string`

Read a text file under home. Truncates at 8000 chars.

### `save_artifact(value_expr: string, kind: string = "auto", name: string = NULL, description: string = NULL) -> string`

Evaluate `value_expr` in `.agent_env`, persist the result either to
the run's `output_dir` (when `delegate_to_r` was called with one) or
to `~/aistack/workspace/<conv>/<turn>/<name>.<ext>`. Records the
artifact (with path, kind, mime_type, size, optional description) on
the delegation's structured return. Returns a workspace URL string to
the contractor for inclusion in its synthesis.

`kind = "auto"` infers from object class:
- `ggplot` → png via `ggsave`
- `htmlwidget` → html via `htmlwidgets::saveWidget`
- `data.frame` → csv via `write.csv`
- otherwise → txt

### `read_skill(name: string) -> string`

Read a markdown file from `skills/<name>.md`. Returns its content. Used
by the contractor to follow standardized procedures.

### Tools NOT in v0

- Network access (no `httr2`, no `download.file`)
- Writes outside `~/aistack/workspace/`
- Package installs

These are exclusions by design. v1 adds sandboxing enforcement.

## Contractor system prompt

Lives in `skills/contractor-prompt.md`. Adapted from databot's prompt
with bank-specific edits.

Behavioral rules (paraphrased):
- Always inspect first — never assume data shape.
- Save plots to artifacts via `save_artifact("p", kind="plot")`, not to
  display.
- Synthesis 50-500 words, leads with finding, references actual numbers.
- If intent is ambiguous, return synthesis explaining why, don't guess.

## Versioning

`mcptools::mcp_server` advertises tool definitions to the client.
Changing a tool's signature breaks LibreChat's expectations. Bump the
delegate_to_r version in its description metadata when the schema
changes; deployment scripts can verify match.

## Skills as a contract

Skills under `skills/*.md` are part of the contract too — the
contractor's prompt advertises them by name. Changing a skill name
without updating the prompt breaks discovery. Add new skills freely;
renames and removals require prompt updates.
