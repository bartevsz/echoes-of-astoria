---
name: project-status-doc
description: "PROJECT_STATUS.md in the repo root is the living status document; update it after every stage, verified facts only"
metadata:
  node_type: memory
  type: project
  originSessionId: b0166c66-c83b-46f9-90b3-bf1843d34197
  modified: 2026-12-22T00:38:39.963Z
---

The user asked on 2026-12-22 for PROJECT_STATUS.md (Polish) in the project root, kept easy to update after each development stage. Its "Jak czytać i aktualizować" section holds the status legend (✅ test, ☑️ manual/render, 🟡 partial, 🔄 in progress, ⬜ not done, ⛔ blocked) and the update checklist.

**Why:** the user wants one document that reflects the real project state, with completed / partial / not done / tested clearly separated and nothing marked done without confirmation.

**How to apply:**
- At the end of each stage, update the test result, statuses, blockers table, project.godot changes, and the changelog (newest first).
- Check every number against the code before writing it; the first draft had several wrong values remembered from earlier context.
- Related: [[feedback-assets-and-discrepancies]] (blocker numbering), [[project-test-workflow]].
