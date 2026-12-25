---
name: project-fresh-start-2026-12-21
description: Echoes of Astoria was restarted from scratch on 2026-12-21; the old code in the system trash is rejected and must not be restored or reused
metadata:
  type: project
---
On 2026-12-21 the user moved the whole previous project (scripts, scenes, data, tests, world.tscn, old project.godot) to the trash and explicitly rejected it entirely. Afterwards (same evening, 19:27–19:56) another session rebuilt phases 0–3 from scratch (scripts/, scenes/, tests/, data/). The root also holds two animation packs: Quaternius `Godot/AnimationLibrary_Godot_Standard.glb` (46 clips, Rigify bones DEF-hand.L/R) and explosive.ws `Unarmed.glb` (64 clips, bones B_L_Hand/B_R_Hand). The packs use different skeletons.

**Why:** the user wants a clean start. Design docs (dokument-projektowy, podzial-agentow) still mention "existing code" and "values from code", and that code no longer counts.
**How to apply:** never copy from ~/.local/share/Trash or cite the old code as a source. Treat the "from code" values in the docs as obsolete. Blender, GIMP and Godot are all on PATH (/usr/bin). Related: [[feedback-assets-and-discrepancies]].
