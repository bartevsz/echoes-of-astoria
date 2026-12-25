---
name: feedback-godot-tool-scripts
description: "Rules for Godot 4 @tool scripts and generated nodes (owner, editor-hint guards, no .tscn overwrites)"
metadata:
  node_type: memory
  type: feedback
  originSessionId: b0166c66-c83b-46f9-90b3-bf1843d34197
  modified: 2026-12-22T23:10:57.075Z
---

User rules (23.12) for @tool scripts, copied into claude/podzial-agentow.md §14:
- nodes created in the editor that must persist get `owner = get_tree().edited_scene_root` after add_child();
- editor logic only under `Engine.is_editor_hint()`; no node creation or heavy work in `_process()` without an explicit trigger (an @export bool used as a button);
- clear previously generated nodes before regenerating (no duplicates);
- never hand-overwrite existing nodes in .tscn files without an explicit request; level-building tools are @tool scripts with a one-shot @export button.

**Why:** generated content must survive in saved scenes, and must not duplicate itself or clobber hand-made scenes.
**How to apply:** pass §14 to every agent that writes @tool or level-generation code. Runtime generators (WorldDressing etc.) aren't @tool, so the rules don't apply to them.
