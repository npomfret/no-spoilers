---
description: Update the current branch from an upstream reference while preserving linear history and other agents' work.
argument-hint: "[--fast | --strict] [upstream]"
disable-model-invocation: true
---

# Update from upstream

Use the shared Git policy in AGENTS.md. Infer the upstream from the tracking branch or remote default when none is supplied; use the remote default branch if it remains ambiguous and say so in the report.

- Inspect status and incoming changes before updating. Preserve unrelated work, including when stashing and restoring it.
- Fetch the upstream and rebase onto it; use `git pull --rebase --autostash` when pulling the configured upstream. Resolve conflicts from both sides' intended behavior and verify the affected result.
- Keep per-command Git settings local to the operation. Stage only the conflict resolutions that belong to this work.
- Default to --strict: run relevant verification for the resulting change. --fast may skip extra checks on a conflict-free update. Use project entry points rather than inventing build commands.
- Use a detached worktree or local branch when isolation is needed. Push only to the remote default branch; prefer `--force-with-lease` if force-pushing is necessary.

Report the upstream, resulting revision, update strategy, resolved conflicts and verification. Task delivery is complete only after its verified commits are landed on the default branch and pushed, as required by the shared Git policy.
