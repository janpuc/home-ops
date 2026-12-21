---
name: paseo-orchestrator
description: Single-lane delegation and peer agent coordination via `delegate` and `paseo` CLI with role separation and quota-aware model routing.
---

# Single-Lane Delegation (`delegate` + `paseo`)

Use `delegate` in `bash` for all subagent and task-agent delegation. Every child runs as a native Paseo Pi agent nested under you in the Paseo sidebar, with live streaming, tap-to-steer, Memini recall, and isolated worktrees.

## Roles and automatic model routing

Run `delegate roles` to inspect live routing. Roles are strictly separated:

- **`scout`**: fast read-only recon across repo, cluster, GitHub, or web (`alibaba/deepseek-v4.1-flash`, medium).
- **`researcher`**: deep read-only synthesis, docs, and architecture recon (`alibaba/deepseek-v4.1-flash`, high).
- **`worker`**: focused edits and verification tests (quota-aware: `minimax/MiniMax-M4` medium, auto-falls back to `alibaba/deepseek-v4.1-flash` if MiniMax quota >= 90%).
- **`reviewer`**: adversarial read-only defect review with `file:line`, failure case, and smallest fix (`alibaba/deepseek-v4.1-flash`, high).
- **`oracle`**: hard architecture decisions and gnarly debugging (`openai/gpt-6.3-astra`, high).

## Common commands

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
- Never pass `--host 127.0.0.1:6767` unless targeting a remote host; local IPC automatically nests children under your `PASEO_AGENT_ID` and inherits your workspace.
