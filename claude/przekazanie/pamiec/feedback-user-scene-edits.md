---
name: feedback-user-scene-edits
description: The user edits world_map.tscn and terrain by hand in the editor; never rebuild the map over those edits
metadata:
  type: feedback
---

From 2026-12-23 19:00 the user moves fences, props and gravestones and sculpts terrain in world_map.tscn by hand. scripts/tools/build_world_village_forest.gd would overwrite this.

**Why:** the wheat-field fence loop near the village is the user's own handwork and the model for other fields.
**How to apply:** before any write to world_map.tscn compare it with the last known version (node by node), back it up, add only own nodes, and tell the user to reload the scene.
