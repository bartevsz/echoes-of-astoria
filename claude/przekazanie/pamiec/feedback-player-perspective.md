---
name: feedback-player-perspective
description: Judge and show every visual result through the player's own in-game FPP camera, not free side cameras
metadata:
  type: feedback
---

Check and present visual work (hands, enemies, ragdolls, fences, landscape) through the player's camera: FPP eye height, the game's FOV, real world_map lighting, real distance and LOD.

**Why:** on 2026-12-23 the user wrote "Używaj żlej perspektywy. Użyj mojej - gracza perspektywy" after bandits' hands were reported as fixed from side close-ups but looked terrible in the game.
**How to apply:** final before/after images come from the player camera in world_map.tscn; side close-ups only help find a cause. Put this rule into every agent brief. See [[project-test-workflow]].
