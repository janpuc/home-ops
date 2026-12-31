#!/bin/sh
# Fail-closed Pi launcher for Paseo K8s pod:
# - Maps PI_* keys to provider env vars only inside Pi processes.
# - Forces AGY_APPROVALS=shadow so Antigravity tool calls pass through agent-guard.ts.
# - Derives MEMINI_NAMESPACE deterministically from workspace root (following Git worktrees)
#   and never falls back to personal/jan.
set -euf

: "${CLAUDE_CONFIG_DIR:=/home/paseo/.pi/agent/claude}"
export CLAUDE_CONFIG_DIR

AGY_APPROVALS=shadow
: "${AGY_APPROVALS_MODE:=allow}"
: "${AGY_ENGINE:=acp}"
: "${AGY_ASK_TOOL:=off}"
: "${AGY_WEB_TOOLS:=off}"
: "${AGY_TURN_TIMEOUT_MIN:=0}"
: "${AGY_INACTIVITY_TIMEOUT_MIN:=10}"
export AGY_APPROVALS AGY_APPROVALS_MODE AGY_ENGINE AGY_ASK_TOOL AGY_WEB_TOOLS AGY_TURN_TIMEOUT_MIN AGY_INACTIVITY_TIMEOUT_MIN

[ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] || [ -z "${PI_CLAUDE_CODE_OAUTH_TOKEN:-}" ] || export CLAUDE_CODE_OAUTH_TOKEN="$PI_CLAUDE_CODE_OAUTH_TOKEN"
[ -n "${ALIBABA_API_KEY:-}" ] || [ -z "${PI_ALIBABA_API_KEY:-}" ] || export ALIBABA_API_KEY="$PI_ALIBABA_API_KEY"
[ -n "${MINIMAX_API_KEY:-}" ] || [ -z "${PI_MINIMAX_API_KEY:-}" ] || export MINIMAX_API_KEY="$PI_MINIMAX_API_KEY"
[ -n "${OPENCODE_API_KEY:-}" ] || [ -z "${PI_OPENCODE_API_KEY:-}" ] || export OPENCODE_API_KEY="$PI_OPENCODE_API_KEY"
[ -n "${OPENAI_API_KEY:-}" ] || [ -z "${PI_OPENAI_API_KEY:-}" ] || export OPENAI_API_KEY="$PI_OPENAI_API_KEY"

resolve_namespace() {
  dir="$(pwd -P)"
  # Follow Git worktrees back to the main repository path so task agents inherit the parent namespace.
  if common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
    case "$common" in
      */.git)
        repo_root="${common%/.git}"
        [ -d "$repo_root" ] && dir="$repo_root"
        ;;
    esac
  fi

  if [ -f "$dir/.memini-namespace" ]; then
    ns="$(head -n 1 "$dir/.memini-namespace" | tr -d '\r\n ')"
    if [ -n "$ns" ]; then
      printf '%s\n' "$ns"
      return 0
    fi
  fi

  case "$dir" in
    /workspace/Work/*)
      rest="${dir#/workspace/Work/}"
      proj="${rest%%/*}"
      printf 'work/%s\n' "$proj"
      ;;
    /workspace/Development/*)
      rest="${dir#/workspace/Development/}"
      proj="${rest%%/*}"
      printf 'homelab/%s\n' "$proj"
      ;;
    *)
      printf 'homelab/scratch\n'
      ;;
  esac
}

unset MEMINI_NAMESPACE_PREFIX
if [ -z "${MEMINI_NAMESPACE:-}" ]; then
  MEMINI_NAMESPACE="$(resolve_namespace)"
  export MEMINI_NAMESPACE
fi

load_project_env() {
  dir="$(pwd -P)"
  if common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
    case "$common" in
      */.git)
        repo_root="${common%/.git}"
        [ -d "$repo_root" ] && dir="$repo_root"
        ;;
    esac
  fi

  proj=""
  case "$dir" in
    /workspace/Work/*)
      rest="${dir#/workspace/Work/}"
      proj="${rest%%/*}"
      ;;
    /workspace/Development/*)
      rest="${dir#/workspace/Development/}"
      proj="${rest%%/*}"
      ;;
  esac

  if [ -n "$proj" ] && [ -f "/home/paseo/.config/project-env/${proj}.env" ]; then
    prev_gh="${GH_TOKEN:-}"
    set -a
    # shellcheck disable=SC1090
    . "/home/paseo/.config/project-env/${proj}.env"
    set +a
    # Keep GITHUB_TOKEN aligned when a project env overrides GH_TOKEN for another GitHub org.
    if [ -n "${GH_TOKEN:-}" ] && [ "$GH_TOKEN" != "$prev_gh" ]; then
      export GITHUB_TOKEN="$GH_TOKEN"
    fi
  fi
}

load_project_env

exec /home/paseo/.npm-global/bin/pi "$@"
