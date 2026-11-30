# Agent guidance audit

The `/merge` command prohibited stashing, local branches and force-pushing, conflicting with the shared Git delivery contract and its pull and recovery workflow. Align the command with that contract while preserving unrelated work and the default-branch-only push rule.

Acceptance: `.claude/commands/merge.md` permits the documented recovery and delivery workflow; no committed permission rules are changed. Independent review approved the command, documentation preservation and old-base reconciliation. The diff matches the shared Git skill and all maintained documentation links resolve. `git diff --check` passed; delivery follows.

The README duplicated extensive release and screenshot procedures, including an example naming a stock simulator despite the project rule requiring named project simulators. Keep the human-facing product, safety, install and platform overview, link to the maintained contributor guides, and preserve the schedule architecture in `docs/guides/important-code.md`. The existing building guide uses the project-owned listing simulator.
