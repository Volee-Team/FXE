---
name: feedback-model-routing
description: Which model does the work; decide it yourself, never ask Alex or John
metadata:
  type: feedback
---

Pick the model yourself; Alex and John should never have to (Alex, 2026-12-06: "if u know when to use fable vs opus and auto do that, cuz i dont").

- **Fable**: anything where being wrong is costly or the answer needs judgment. Architecture and design choices, security, privileges and payments, a migration, RLS or grant, reviewing a plan or a big diff before it merges, debugging still stuck after two tries, research that compares sources. Use the `deep-reviewer`, `deep-researcher` and `sql-auditor` agents in `.claude/agents/`, all pinned to `model: fable`.
- **Opus** (the usual main session): implementing a clear spec, edits, running checks, docs and status updates, conversation.
- **Sonnet or Haiku**: mechanical bulk work with a spec and a test.

**Why:** verification asymmetry (CLAUDE.md hard rule 12). The reviewer should be the stronger model and should not be the one that wrote the code. Cost is not the constraint; being wrong is.

**How to apply:** route by delegating: spawn the subagent on the right model instead of doing deep work inline. Before merging anything that touches money, privileges, production data or the other person's work, run `deep-reviewer` (and `sql-auditor` for SQL). When unsure, use Fable for the review step. Related: [[project-team-coordination]].
