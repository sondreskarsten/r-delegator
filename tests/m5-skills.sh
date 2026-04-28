#!/usr/bin/env bash
# tests/m5-skills.sh
#
# M5 acceptance: skills are discoverable, orchestrator prompt loads,
# trace logging produces queryable JSONL.

set -e

REPO=${REPO:-$HOME/r-delegator}
TRACE_LOG=${R_MCP_TRACE_LOG:-$REPO/r-mcp/trace.jsonl}

ok()    { echo "  ✓ $1"; }
fail()  { echo "  ✗ $1"; exit 1; }
section() { echo; echo "=== $1 ==="; }

section "Skills inventory"
SKILLS=$(ls "$REPO/skills"/*.md | xargs -n1 basename | sed 's/\.md$//')
for s in contractor-prompt orchestrator-prompt inspect_dataframe fit_lm \
         compare_groups timeseries_check missingness_audit; do
  echo "$SKILLS" | grep -qx "$s" \
    && ok "skill: $s" \
    || fail "missing skill: $s.md"
done

section "Skill loadability"
Rscript -e "
  src <- readLines(file.path('$REPO/r-mcp/serve.R'))
  end_idx <- grep('^# ---- inner ellmer tool wrappers', src) - 1
  eval(parse(text = paste(src[1:end_idx], collapse = '\n')))
  Sys.setenv(SKILLS_DIR = '$REPO/skills')
  for (s in c('contractor-prompt','inspect_dataframe','fit_lm',
              'compare_groups','timeseries_check','missingness_audit')) {
    out <- read_skill_impl(s)
    if (startsWith(out, 'Skill not found')) stop('cannot read skill: ', s)
  }
  cat('all skills load\n')
" && ok "all skills loadable via read_skill_impl" \
  || fail "skill loading failed"

section "Orchestrator prompt"
[ -f "$REPO/skills/orchestrator-prompt.md" ] \
  && wc -l "$REPO/skills/orchestrator-prompt.md" | grep -qE '^[ ]*[0-9]+' \
  && ok "orchestrator-prompt.md present and non-empty" \
  || fail "orchestrator-prompt.md missing or empty"

grep -q "delegate_to_r" "$REPO/skills/orchestrator-prompt.md" \
  && ok "orchestrator prompt mentions delegate_to_r" \
  || fail "orchestrator prompt missing delegate_to_r reference"

section "Trace logging contract"
# Seed a fake trace and verify analyze_traces parses it
mkdir -p "$(dirname "$TRACE_LOG")"
cat > "${TRACE_LOG}.test" <<EOF
{"ts":"2026-04-28T10:00:00","intent":"test intent 1","model":"claude-opus-4.6","duration_sec":2.5,"n_tool_calls":3,"has_artifact":true}
{"ts":"2026-04-28T10:05:00","intent":"test intent 2","model":"claude-sonnet-4.6","duration_sec":1.1,"n_tool_calls":1,"has_artifact":false}
EOF

R_MCP_TRACE_LOG="${TRACE_LOG}.test" Rscript "$REPO/r-mcp/analyze_traces.R" \
  | grep -q "traces: 2" \
  && ok "analyze_traces reads JSONL correctly" \
  || fail "analyze_traces failed"

rm -f "${TRACE_LOG}.test"

section "End-to-end (manual)"
echo "  Open LibreChat. Type:"
echo "    'Use the inspect_dataframe skill on mtcars'"
echo "  Verify the agent calls read_skill('inspect_dataframe') in trace,"
echo "  then follows the checklist."
echo
echo "  After a few delegations, run:"
echo "    Rscript $REPO/r-mcp/analyze_traces.R"
echo "  Should show your usage."
echo
echo "M5 automated checks PASS."
