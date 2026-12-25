---
name: feedback-agents-split-for-buildings
description: For every building or location, run separate agents for models/props, for interiors and for textures (standing authorization)
metadata:
  type: feedback
---

When making a building or location, always run separate agents: one for models/props, a second for interiors, a third for textures; the coordinator makes the architecture and the scene.

**Why:** on 2026-12-23, during the castle task, the user wrote "dODAJ drugiego agenta pracującego nad interiorami, trzeciego nad teksturami i zawsze tak twórz!" Limit from the same day: 6 agents.
**How to apply:** start them at once with one shared plan file (rooms, coordinates, material slots) and clear file ownership. See [[feedback-player-perspective]], [[feedback-textures-drawn-anew]].
