#!/usr/bin/env bash
# Smart single-lane delegation and cross-project handoff router for Paseo agents.
# Wraps `paseo run --provider pi` and `paseo send` with role separation,
# quota-aware model routing, strict modelScope validation, and clean
# cross-project workspace resolution (unsetting PASEO_WORKSPACE_ID when targeting
# another project so `--cwd` lands in the target project and Memini namespace).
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
  "claude-bridge/claude-sonnet-5-6"
  "claude-bridge/claude-opus-5-6"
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
  delegate handoff <project> [options] "<brief>"
  delegate roles
  delegate ls

Roles (same-project delegation):
  scout        Fast read-only recon (repo, cluster, GitHub, web)
  researcher   Deep read-only synthesis, docs, and architecture recon
  worker       Focused implementation, edits, and verification tests
  reviewer     Adversarial review (file:line defects, failure case, smallest fix)
  oracle       Hard architecture decisions, complex debugging, second opinion

Cross-project coordination:
  handoff <project>   Message an existing agent in <project> via `paseo send`,
                      or spawn a peer Pi agent inside `/workspace/Development/<project>`
                      (or `/workspace/Work/<project>`) so it loads that project's
                      own Memini namespace and workspace.

Options:
  --worktree <branch>   Isolate edits in a new Git worktree on <branch>
  --base <ref>          Base ref for --worktree (optional)
  --cwd <path>          Working directory (unsets PASEO_WORKSPACE_ID so Paseo honors it)
  --model <id>          Override routed model (validated against allowlist)
  --thinking <level>    Override thinking level (low|medium|high)
  --title <text>        Custom agent title (prefixed with [role] or [handoff])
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
    handoff)
      if usage_source_healthy claude 90; then
        echo "claude-bridge/claude-sonnet-5-6|medium"
      else
        echo "antigravity/gemini-4-neon|high"
      fi
      ;;
    *)
      echo "delegate: unknown role '$role' (expected: scout, researcher, worker, reviewer, oracle, handoff)" >&2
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

resolve_project_dir() {
  local target="$1"
  if [[ "$target" == /* ]] && [[ -d "$target" ]]; then
    printf '%s\n' "$target"
    return 0
  fi
  if [[ -d "/workspace/Development/${target}" ]]; then
    printf '/workspace/Development/%s\n' "$target"
    return 0
  fi
  if [[ -d "/workspace/Work/${target}" ]]; then
    printf '/workspace/Work/%s\n' "$target"
    return 0
  fi
  local from_registry
  from_registry="$(paseo project ls --json 2>/dev/null | jq -r --arg n "$target" '
    [.[] | select(.name == $n) | .path] | first // empty
  ' 2>/dev/null || true)"
  if [[ -n "$from_registry" ]] && [[ -d "$from_registry" ]]; then
    printf '%s\n' "$from_registry"
    return 0
  fi
  echo "delegate: unknown project '$target'. Available Paseo projects:" >&2
  paseo project ls >&2 || true
  return 1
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
    for r in scout researcher worker reviewer oracle handoff; do
      IFS='|' read -r m th <<<"$(route_role_model "$r")"
      case "$r" in
        scout) desc="Fast read-only recon" ;;
        researcher) desc="Deep read-only synthesis" ;;
        worker) desc="Implementation and tests (quota-aware)" ;;
        reviewer) desc="Adversarial defect review" ;;
        oracle) desc="Architecture and hard debugging" ;;
        handoff) desc="Cross-project peer coordination" ;;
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

TARGET_PROJECT=""
if [[ "$ROLE" == "handoff" ]]; then
  if [[ $# -lt 1 ]]; then
    echo "delegate: handoff requires <project> and <brief>" >&2
    usage >&2
    exit 2
  fi
  TARGET_PROJECT="$1"
  shift
fi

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

CALLER_PROJECT="$(basename "$(pwd -P)")"

if [[ "$ROLE" == "handoff" ]]; then
  TARGET_DIR="$(resolve_project_dir "$TARGET_PROJECT")"
  TARGET_NAME="$(basename "$TARGET_DIR")"
  HANDOFF_PROMPT="[Cross-project handoff from ${CALLER_PROJECT}] ${TASK}"

  # Prefer messaging an existing non-closed agent in the target project.
  EXISTING_ID="$(paseo ls --json 2>/dev/null | jq -r --arg dir "$TARGET_DIR" --arg self "${PASEO_AGENT_ID:-}" '
    [.[] | select(.id != $self and (.status != "closed") and ((.cwd == $dir) or (.cwd | startswith($dir + "/")))) | .id]
    | first // empty
  ' 2>/dev/null || true)"

  if [[ -n "$EXISTING_ID" ]]; then
    SEND_ARGS=(send "$EXISTING_ID" --behavior queue --json)
    if [[ "$NO_WAIT" == "true" ]]; then
      SEND_ARGS+=(--no-wait)
    fi
    SEND_ARGS+=("$HANDOFF_PROMPT")
    paseo "${SEND_ARGS[@]}" >/dev/null
    echo "delegate: handoff project=${TARGET_NAME} mode=send agent=${EXISTING_ID}"
    if [[ "$NO_WAIT" == "false" ]]; then
      echo "=== OUTPUT (${EXISTING_ID:0:7}) ==="
      paseo logs "$EXISTING_ID" | tail -n 80
    fi
    exit 0
  fi

  # Otherwise spawn a fresh peer agent inside the target project's own workspace.
  IFS='|' read -r ROUTED_MODEL ROUTED_THINKING <<<"$(route_role_model handoff)"
  MODEL="${MODEL_OVERRIDE:-$ROUTED_MODEL}"
  THINKING="${THINKING_OVERRIDE:-$ROUTED_THINKING}"

  if ! is_allowed_model "$MODEL"; then
    echo "delegate: model '$MODEL' is not in the allowed modelScope list" >&2
    exit 2
  fi

  SHORT_TASK="$(printf '%s' "$TASK" | tr '\n' ' ' | cut -c1-56)"
  TITLE="[handoff from ${CALLER_PROJECT}] ${TITLE_ARG:-$SHORT_TASK}"

  ARGS=(
    run
    --provider pi
    --model "$MODEL"
    --thinking "$THINKING"
    --cwd "$TARGET_DIR"
    --title "$TITLE"
    --label "role=handoff"
    --label "from_project=${CALLER_PROJECT}"
    --label "routed_model=${MODEL}"
    --json
  )
  if [[ "$NO_WAIT" == "true" ]]; then
    ARGS+=(--no-wait)
  else
    ARGS+=(--wait-timeout "$WAIT_TIMEOUT")
  fi
  ARGS+=("$HANDOFF_PROMPT")

  # Unset PASEO_WORKSPACE_ID so Paseo creates/selects a workspace in TARGET_DIR, not the caller's workspace.
  RAW_OUT="$(env -u PASEO_WORKSPACE_ID paseo "${ARGS[@]}")"
  JSON_OUT="$(printf '%s\n' "$RAW_OUT" | sed -n '/^{/,$p')"
  AGENT_ID="$(printf '%s\n' "$JSON_OUT" | jq -r '.agentId // .id // empty' 2>/dev/null || true)"
  STATUS="$(printf '%s\n' "$JSON_OUT" | jq -r '.status // "started"' 2>/dev/null || echo "started")"

  echo "delegate: handoff project=${TARGET_NAME} mode=spawn model=${MODEL} thinking=${THINKING} agent=${AGENT_ID:-unknown} status=${STATUS}"
  if [[ "$NO_WAIT" == "false" ]] && [[ -n "$AGENT_ID" ]]; then
    echo "=== OUTPUT (${AGENT_ID:0:7}) ==="
    paseo logs "$AGENT_ID"
  fi
  exit 0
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

if [[ -n "$CWD_ARG" ]]; then
  # Unset PASEO_WORKSPACE_ID when overriding --cwd so Paseo honors the requested directory.
  RAW_OUT="$(env -u PASEO_WORKSPACE_ID paseo "${ARGS[@]}")"
else
  RAW_OUT="$(paseo "${ARGS[@]}")"
fi

JSON_OUT="$(printf '%s\n' "$RAW_OUT" | sed -n '/^{/,$p')"
AGENT_ID="$(printf '%s\n' "$JSON_OUT" | jq -r '.agentId // .id // empty' 2>/dev/null || true)"
STATUS="$(printf '%s\n' "$JSON_OUT" | jq -r '.status // "started"' 2>/dev/null || echo "started")"

echo "delegate: role=${ROLE} model=${MODEL} thinking=${THINKING} agent=${AGENT_ID:-unknown} status=${STATUS}"

if [[ "$NO_WAIT" == "false" ]] && [[ -n "$AGENT_ID" ]]; then
  echo "=== OUTPUT (${AGENT_ID:0:7}) ==="
  paseo logs "$AGENT_ID"
fi
