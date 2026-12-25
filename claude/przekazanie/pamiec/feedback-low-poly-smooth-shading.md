---
name: feedback-low-poly-smooth-shading
description: Art style rule — low poly means few triangles but SMOOTH shading; never flat/faceted shading
metadata:
  node_type: memory
  type: feedback
  originSessionId: b0166c66-c83b-46f9-90b3-bf1843d34197
  modified: 2026-12-23T09:07:02.535Z
---

Low poly in Echoes of Astoria = low triangle count with smooth-shaded normals (shade smooth in Blender). No flat shading, no hard edges across a whole model. Split normals only where a sharp edge is intended (e.g. a blade edge). Style references: Oblivion, Dark Messiah, Blade of Darkness. The rule is in claude/dokument-projektowy.md "Styl i inspiracje" (added 2026-12-23).

**Why:** the user pasted this as a style correction after generated assets came out faceted/flat-shaded.

**How to apply:** every Blender generator brief and every Godot-built mesh (SurfaceTool/ArrayMesh) must produce smooth normals; review screenshots for visible facets. Related: [[feedback-assets-and-discrepancies]].

Material rule (same date): building looks — monastery Ala Sol included — come from the user's 15-tile dark-fantasy texture sheet assets/concepts/tekstury_budynkow_arkusz.png (walls/masonry, roofing, structures/details). One coherent palette and wear family (weathering, moss, soot, rust); new assets match that palette, not separate references.
