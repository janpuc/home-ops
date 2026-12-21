---
name: paseo-orchestrator
description: Spawn child task agents in isolated worktrees and message peer agents via Paseo CLI without eager daemon MCP bloat.
---

# Paseo Orchestration via CLI

Use the `paseo` CLI directly in `bash` when you want to delegate a multi-file task to a child task agent nested in the Paseo sidebar, or steer an existing peer agent.

## Spawn a child task agent

```bash
paseo run --host 127.0.0.1:6767 --provider pi --worktree "<branch-or-task>" "<clear task brief>"
```

- Use `--worktree` when editing files in parallel with other agents so each task stays isolated on its own branch.
- Omit `--worktree` for read-only recon or advisor reviews, or use `pi-subagents` (`scout`, `worker`, `reviewer`, `oracle`) for quick ephemeral work.

## List and message agents

```bash
paseo agent ls --host 127.0.0.1:6767
paseo send --host 127.0.0.1:6767 <agent-id> "<follow-up instruction>"
```
