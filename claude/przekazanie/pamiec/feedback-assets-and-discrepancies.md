---
name: feedback-assets-and-discrepancies
description: In Echoes of Astoria, report design-vs-repo conflicts as blockers instead of resolving them; use TODO(blocker: Bn) for missing values
metadata:
  type: feedback
---
Conflicts between the design doc and the repo/assets go into the report as open blockers, not silently fixed. Missing or unconfirmed values get `TODO(blocker: Bn)` placeholders. Every project.godot change must be listed in the report. Existing assets the user added are extended, never regenerated.

**Why:** user restated these rules explicitly (2026-12-21).
**How to apply:** end each work chunk with a report (assets used, missing files/placeholders, project.godot changes, discrepancies). See [[project-fresh-start-2026-12-21]].
