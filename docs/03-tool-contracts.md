# 03 — Tool Contracts

## Tier 1 → Tier 2: `delegate_to_r`

This is the single tool LibreChat's orchestrator Claude sees.

### MCP tool definition (advertised by R MCP server)

```json
{
  "name": "delegate_to_r",
  "description": "Delegate an analysis task to a specialist Claude agent running inside the user's live R session. Use this whenever you need to inspect, transform, model, or visualize the user's data. The R agent will execute code, iterate as needed, and return a synthesis. Do not use this for general R questions you can answer from training; use it only when the answer requires reading the user's actual data or session.",
  "inputSchema": {
    "type": "object",
    "required": ["intent"],
    "properties": {
      "intent": {
        "type": "string",
        "description": "Plain-language description of what to find out or do. Be specific about objects, columns, time ranges if the user mentioned them. The R agent will translate this into code."
      },
      "context_hints": {
        "type": "string",
        "description": "Optional. Things the R agent should know but the user didn't repeat — e.g. 'we've been discussing the konkurs_master dataframe' or 'the user is interested in 2024 only'."
      },
      "model": {
        "type": "string",
        "description": "Optional. Bridge model name. Defaults to claude-opus-4.6. Use claude-sonnet-4.6 for routine data work to save tokens.",
        "default": "claude-opus-4.6"
      }
    }
  }
}
```

### Return shape

```json
{
  "synthesis": "The konkurs_master dataframe has 159,280 rows. Bankruptcies in 2024 totaled 8,432, peaking in October (1,103) and lowest in July (502). The naceCode column has 12% missing values, concentrated in pre-2010 records. I saved the monthly trend as a plot — see workspace.",
  "trace": [
    "ran str(konkurs_master)",
    "computed bankruptcy counts grouped by month for 2024",
    "checked naceCode missingness via naniar::miss_var_summary",
    "saved ggplot to workspace/abc123/turn-7/monthly_trend.png"
  ],
  "artifact": {
    "kind": "plot",
    "path": "/home/rstudio-server/aistack/workspace/abc123/turn-7/monthly_trend.png",
    "workspace_url": "/workspace/abc123/turn-7/monthly_trend"
  }
}
```

`trace` is a list of strings, one per Tier 2 tool call. The delegation
card streams these in order as the contractor works.

`artifact` is `null` when the answer is text-only.

### Failure modes

If the contractor agent errors out (R syntax error after retries,
timeout, missing object), return:

```json
{
  "synthesis": "I couldn't complete this. The R session doesn't have an object called `kunngjoring`. Did you mean `kunngjoring_inventory`?",
  "trace": ["ran ls() — found 47 objects, none matching kunngjoring", "tried `exists(\"kunngjoring\")` — FALSE"],
  "artifact": null
}
```

Errors are conversational. The orchestrator gets a useful answer it can
relay. Never throw HTTP errors back to LibreChat — those are unrecoverable
from the orchestrator's perspective.

## Tier 2 internal tools (contractor uses these)

Not visible to Tier 1. Defined on the ellmer agent inside the MCP server.

### `run_code(code: string) -> string`

Evaluate R code in the contractor's R session. Captures stdout, stderr,
and the value of the last expression (formatted via `capture.output`).
Returns combined output as text, truncated to 4000 chars.

```r
ellmer::tool(
  function(code) {
    out <- capture.output({
      tryCatch(
        print(eval(parse(text = code), envir = .agent_env)),
        error = function(e) cat("ERROR:", conditionMessage(e))
      )
    })
    paste(head(out, 200), collapse = "\n")
  },
  name = "run_code",
  description = "Evaluate R code. Returns printed output of the last expression. Use this for inspection, transformation, plotting (saves to workspace via ggsave).",
  arguments = list(
    code = type_string("R code to execute")
  )
)
```

### `inspect_var(name: string) -> string`

Cheaper than `run_code` for the common "what's in X" pattern. Returns a
combined `class()`, `dim()`, `head()`, `summary()` for the named object.

### `list_files(path: string) -> string`

Wraps `list.files(path, full.names = TRUE)`. Restricted to user's home
directory. No globbing into system paths.

### `save_artifact(content: any, kind: string) -> string`

Save a tibble, ggplot, htmlwidget, or string to the workspace dir. Returns
the workspace_url for the agent to embed in its synthesis.

### `read_file(path: string) -> string`

Read a text file (CSV, JSON, R, md). Restricted to home dir. Truncated.

### Tools NOT included in v0

- Network access from the contractor (no `httr2`, no `download.file`).
- Writing to anywhere outside `~/aistack/workspace/`.
- Installing packages.
- Modifying the user's session state (the contractor's R is separate).

These are exclusions by design, not yet by enforcement. v1 adds
sandboxing.

## Contractor system prompt

Lives in `skills/contractor-prompt.md`. Adapted from databot's
prompt with bank-specific edits. See that file for the full text.

Key behavioral rules:

- Always run a `run_code` first to inspect, never assume the data shape.
- Save plots to workspace via `ggsave()` — never return raw image bytes.
- Synthesis at end must be 50-500 words. No code dumps.
- If the user's intent is ambiguous, return a synthesis that says so —
  don't spend tool calls guessing.

## Versioning

The MCP tool definition is part of the API. Changing it breaks LibreChat's
expectations. Version bumps require a corresponding update to LibreChat's
expected tool schema.

Each MCP tool advertises a `version` field in its description metadata —
the deployment script verifies it matches what LibreChat expects, fails
loudly if not.
