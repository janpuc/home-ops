#!/usr/bin/env bash
# Smart single-lane delegation router for Paseo child agents.
# Wraps `paseo run --provider pi` with role separation, quota-aware model routing,
# strict modelScope validation, and Paseo parent nesting (via PASEO_AGENT_ID).
set -euo pipefail

ALLOWED_MODELS=(
  "alibaba/deepseek-v4.1-flash"
  "alibaba/deepseek-v4-pro"
  "alibaba/qwen3.8-max"
  "minimax/MiniMax-M4"
  "minimax/MiniMax-M4-Highspeed"
  "minimax/MiniMax-M3.1-Flash"
  "opencode-go/deepseek-v4.1-flash"
  "opencode-go/minimax-m4"
  "openai/gpt-6.3-astra"
  "openai/gpt-6.2-sol"
  "claude-bridge/claude-sonnet-5-5"
  "claude-bridge/claude-opus-5-5"
  "claude-bridge/claude-fable-5-2"
  "claude-bridge/claude-haiku-5-5"
  "antigravity/gemini-4-neon"
  "antigravity/gemini-4-carbon"
  "antigravity/gemini-4-hydrogen"
  "google-ai-ultra/gemini-4-neon"
  "google-ai-ultra/gemini-4-carbon"
  "google-ai-ultra/gemini-4-hydrogen"
)

usage() {
  cat <<'EOF'
Usage:
  delegate <role> [options] "<task>"
  delegate roles
  delegate ls

Roles:
  scout        Fast read-only recon (repo, cluster, GitHub, web)
  researcher   Deep read-only synthesis, docs, and architecture recon
  worker       Focused implementation, edits, and verification tests
  reviewer     Adversarial review (file:line defects, failure case, smallest fix)
  oracle       Hard architecture decisions, complex debugging, second opinion

Options:
  --worktree <branch>   Isolate edits in a new Git worktree on <branch>
  --base <ref>          Base ref for --worktree (optional)
  --cwd <path>          Working directory (defaults to caller workspace/cwd)
  --model <id>          Override routed model (validated against allowlist)
  --thinking <level>    Override thinking level (low|medium|high)
  --title <text>        Custom agent title (prefixed with [role])
  --no-wait             Return immediately with agent ID (for parallel fan-out)
  --timeout <duration>  Wait timeout when blocking (default: 15m)
EOF
}

is_allowed_model() {
  local candidate="$1"
  local m
  for m in "${ALLOWED_MODELS[@]}"; do
    if [[ "$m" == "$candidate" ]]; then
      return 0
    fi
  done
  return 1
}

# Read cached Paseo usage percentages without triggering an external refresh.
# Returns 0 (healthy) if the source has no window >= threshold (default 90%), 1 otherwise.
usage_source_healthy() {
  local source_id="$1"
  local threshold="${2:-90}"
  local usage_json max_pct
  usage_json="$(paseo usage --json 2>/dev/null || echo '[]')"
  max_pct="$(printf '%s' "$usage_json" | jq -r --arg s "$source_id" '
    [.[] | select(.sourceId == $s and .report.status == "available")
      | .report.windows[]? | select(.usedPct != null) | .usedPct]
    | if length == 0 then 0 else max end
  ' 2>/dev/null || echo 0)"
  awk -v p="${max_pct:-0}" -v t="$threshold" 'BEGIN { exit !(p < t) }'
}

route_role_model() {
  local role="$1"
  case "$role" in
    scout)
      echo "alibaba/deepseek-v4.1-flash|medium"
      ;;
    researcher)
      echo "alibaba/deepseek-v4.1-flash|high"
      ;;
    worker)
      if usage_source_healthy minimax 90; then
        echo "minimax/MiniMax-M4|medium"
      else
        echo "alibaba/deepseek-v4.1-flash|medium"
      fi
      ;;
    reviewer)
      echo "alibaba/deepseek-v4.1-flash|high"
      ;;
    oracle)
      echo "openai/gpt-6.3-astra|high"
      ;;
    *)
      echo "delegate: unknown role '$role' (expected: scout, researcher, worker, reviewer, oracle)" >&2
      return 1
      ;;
  esac
}

role_preamble() {
  local role="$1"
  case "$role" in
    scout)
      printf '%s\n\n' "[Role: scout | Read-only recon. Make no edits. Return compressed findings with exact file:line references and verified command output.]"
      ;;
    researcher)
      printf '%s\n\n' "[Role: researcher | Read-only research and synthesis. Make no edits. Verify claims against files, docs, or live state and cite sources.]"
      ;;
    worker)
      printf '%s\n\n' "[Role: worker | Focused implementation. Make clean minimal edits, run verification tests/checks, and report changed files and exact test results.]"
      ;;
    reviewer)
      printf '%s\n\n' "[Role: reviewer | Read-only adversarial review. Make no edits. Report each defect with file:line, what goes wrong (with a concrete example), and the smallest fix.]"
      ;;
    oracle)
      printf '%s\n\n' "[Role: oracle | Read-only architectural and debugging advisor. Make no edits. Verify assumptions in code/state first and give a direct, concrete recommendation.]"
      ;;
  esac
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 2
fi

case "$1" in
  -h|--help|help)
    usage
    exit 0
    ;;
  roles)
    printf '%-12s %-32s %-10s %s\n' "ROLE" "ROUTED MODEL" "THINKING" "PURPOSE"
    for r in scout researcher worker reviewer oracle; do
      IFS='|' read -r m th <<<"$(route_role_model "$r")"
      case "$r" in
        scout) desc="Fast read-only recon" ;;
        researcher) desc="Deep read-only synthesis" ;;
        worker) desc="Implementation and tests (quota-aware)" ;;
        reviewer) desc="Adversarial defect review" ;;
        oracle) desc="Architecture and hard debugging" ;;
      esac
      printf '%-12s %-32s %-10s %s\n' "$r" "$m" "$th" "$desc"
    done
    exit 0
    ;;
  ls|status)
    exec paseo ls
    ;;
esac

ROLE="$1"
shift

WORKTREE_BRANCH=""
BASE_REF=""
CWD_ARG=""
MODEL_OVERRIDE=""
THINKING_OVERRIDE=""
TITLE_ARG=""
NO_WAIT="false"
WAIT_TIMEOUT="15m"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --worktree)
      WORKTREE_BRANCH="$2"
      shift 2
      ;;
    --base)
      BASE_REF="$2"
      shift 2
      ;;
    --cwd)
      CWD_ARG="$2"
      shift 2
      ;;
    --model)
      MODEL_OVERRIDE="$2"
      shift 2
      ;;
    --thinking)
      THINKING_OVERRIDE="$2"
      shift 2
      ;;
    --title)
      TITLE_ARG="$2"
      shift 2
      ;;
    --no-wait)
      NO_WAIT="true"
      shift
      ;;
    --timeout)
      WAIT_TIMEOUT="$2"
      shift 2
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "delegate: unknown option '$1'" >&2
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

TASK="$*"
if [[ -z "$TASK" ]]; then
  echo "delegate: missing task prompt" >&2
  usage >&2
  exit 2
fi

IFS='|' read -r ROUTED_MODEL ROUTED_THINKING <<<"$(route_role_model "$ROLE")"
MODEL="${MODEL_OVERRIDE:-$ROUTED_MODEL}"
THINKING="${THINKING_OVERRIDE:-$ROUTED_THINKING}"

if ! is_allowed_model "$MODEL"; then
  echo "delegate: model '$MODEL' is not in the allowed modelScope list" >&2
  printf 'Allowed models:\n' >&2
  printf '  %s\n' "${ALLOWED_MODELS[@]}" >&2
  exit 2
fi

SHORT_TASK="$(printf '%s' "$TASK" | tr '\n' ' ' | cut -c1-56)"
TITLE="[${ROLE}] ${TITLE_ARG:-$SHORT_TASK}"
FULL_PROMPT="$(role_preamble "$ROLE")${TASK}"

ARGS=(
  run
  --provider pi
  --model "$MODEL"
  --thinking "$THINKING"
  --title "$TITLE"
  --label "role=${ROLE}"
  --label "routed_model=${MODEL}"
  --json
)

if [[ -n "$WORKTREE_BRANCH" ]]; then
  ARGS+=(--new-workspace worktree --worktree-mode branch-off --new-branch "$WORKTREE_BRANCH")
  if [[ -n "$BASE_REF" ]]; then
    ARGS+=(--base "$BASE_REF")
  fi
fi

if [[ -n "$CWD_ARG" ]]; then
  ARGS+=(--cwd "$CWD_ARG")
fi

if [[ "$NO_WAIT" == "true" ]]; then
  ARGS+=(--no-wait)
else
  ARGS+=(--wait-timeout "$WAIT_TIMEOUT")
fi

ARGS+=("$FULL_PROMPT")

RAW_OUT="$(paseo "${ARGS[@]}")"
JSON_OUT="$(printf '%s\n' "$RAW_OUT" | sed -n '/^{/,$p')"
AGENT_ID="$(printf '%s\n' "$JSON_OUT" | jq -r '.agentId // .id // empty' 2>/dev/null || true)"
STATUS="$(printf '%s\n' "$JSON_OUT" | jq -r '.status // "started"' 2>/dev/null || echo "started")"

echo "delegate: role=${ROLE} model=${MODEL} thinking=${THINKING} agent=${AGENT_ID:-unknown} status=${STATUS}"

if [[ "$NO_WAIT" == "false" ]] && [[ -n "$AGENT_ID" ]]; then
  echo "=== OUTPUT (${AGENT_ID:0:7}) ==="
  paseo logs "$AGENT_ID"
fi
