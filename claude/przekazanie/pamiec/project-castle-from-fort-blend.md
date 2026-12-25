---
name: project-castle-from-fort-blend
description: "Castle expanded from the user's ~/fort.blend: who owns which files, where the plan and the safety snapshots are, what is undecided"
metadata:
  node_type: memory
  type: project
  originSessionId: b0166c66-c83b-46f9-90b3-bf1843d34197
  modified: 2026-12-23T21:21:40.864Z
---

Since 2026-12-23 the castle is being built from the user's `~/fort.blend` (never write to it; work on a copy).
Shared plan: `assets/blender/castle_plan.py` -> `data/world/castle_plan.json`. Coordinator: `generate_castle.py` (architecture), door script, castle scene.
Separate agents: props (`generate_castle_props.py`, `assets/models/castle/props/`), textures (`materials/castle/`, `assets/textures/castle/`), interiors (`castle_interiors.py`, `generate_castle_interior_trim.py`, `data/world/castle_interiors.json`).
Undecided: where on the world map it stands (the old Fort place is too small; terrain needs the user's consent).

**Why:** the user said on 2026-12-23 "make sure nic nie jest utracone w trakcie" after a usage limit cut off four agents.
**How to apply:** run `/home/bartevsz/echoes-archiwum-2026-12-23/migawki/migawka.sh` before risky steps (hard-link snapshots of project and scratch, never deletes); agents keep POSTEP.md in their scratch folders; after a limit resume the same agents with SendMessage. See [[feedback-agents-split-for-buildings]], [[feedback-user-scene-edits]], [[feedback-player-perspective]].
