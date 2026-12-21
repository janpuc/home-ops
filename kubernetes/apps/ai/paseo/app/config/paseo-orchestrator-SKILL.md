---
name: paseo-orchestrator
description: Single-lane delegation and cross-project handoff via `delegate` and `paseo` CLI with role separation and quota-aware model routing.
---

# Single-Lane Delegation and Cross-Project Handoff (`delegate` + `paseo`)

Use `delegate` in `bash` for all subagent delegation and cross-project coordination. Every child runs as a native Paseo Pi agent nested in the Paseo sidebar with live streaming, tap-to-steer, Memini recall, and isolated worktrees.

## Roles and automatic model routing

Run `delegate roles` to inspect live routing. Roles are strictly separated:

- **`scout`**: fast read-only recon across repo, cluster, GitHub, or web (`alibaba/deepseek-v4.1-flash`, medium).
- **`researcher`**: deep read-only synthesis, docs, and architecture recon (`alibaba/deepseek-v4.1-flash`, high).
- **`worker`**: focused edits and verification tests (quota-aware: `minimax/MiniMax-M4` medium, auto-falls back to `alibaba/deepseek-v4.1-flash` if MiniMax quota >= 90%).
- **`reviewer`**: adversarial read-only defect review with `file:line`, failure case, and smallest fix (`alibaba/deepseek-v4.1-flash`, high).
- **`oracle`**: hard architecture decisions and gnarly debugging (`openai/gpt-6.3-astra`, high).
- **`handoff <project>`**: cross-project coordination with another Paseo project (`claude-bridge/claude-sonnet-5-6` medium, falls back to `antigravity/gemini-4-neon` high if Claude quota >= 90%).

## Cross-project coordination (CRITICAL)

When asked to coordinate with another project (for example `home-assistant`, `network`, `dotfiles`, `bigmouth`):

```bash
delegate handoff home-assistant "External Gatus check on https://hass.janpuc.com gets 403 Forbidden (XFF 31.179.213.26). Please investigate from the HA side and propose the safe fix."
```

- **Do not inspect or edit another project's repo or MCP resources yourself** when asked to coordinate with that project. Hand off immediately via `delegate handoff <project>` so that project's own agent runs inside its own workspace with its own `MEMINI_NAMESPACE` (`homelab/<project>`) and operational constraints.
- `delegate handoff <project>` automatically messages an existing non-closed agent in `<project>` via `paseo send`, or spawns a peer Pi agent in `/workspace/Development/<project>` (unsetting `PASEO_WORKSPACE_ID` so Paseo opens a workspace in the target project instead of the caller's workspace).

## Same-project delegation

```bash
# Synchronous recon or review (returns child output directly)
delegate scout "Map all ExternalSecrets in kubernetes/apps/ai and report missing keys"
delegate reviewer "Review git diff main..HEAD for defects"
delegate oracle "Diagnose why Envoy rejects TLS 1.2 on envoy-internal"

# Isolated implementation in its own Git worktree and branch
delegate worker --worktree feat/my-fix "Implement X and run verification tests"

# Parallel fan-out (launch multiple children without waiting, then wait or inspect)
delegate scout --no-wait --title "Cluster alerts" "Check firing Prometheus alerts"
delegate scout --no-wait --title "Flux status" "Check Flux kustomizations and helmreleases"
paseo wait <agent-id>
paseo logs <agent-id>
```

## Steer, inspect, and clean up

```bash
delegate ls                        # list active Paseo agents
paseo send <agent-id> "<message>"  # steer an existing child or peer agent
paseo logs <agent-id>              # read child output
paseo stop <agent-id>              # interrupt a running child
paseo archive <agent-id>           # archive a finished child from the sidebar
```

## Rules

- Do not pass `--model` unless the user explicitly asks for a specific model (overrides are validated against the allowlist).
- Always use `--worktree <branch>` when delegating `worker` edits in parallel with other work.
- Never pass `--host 127.0.0.1:6767` unless targeting a remote host; local IPC automatically nests children under your `PASEO_AGENT_ID`.
