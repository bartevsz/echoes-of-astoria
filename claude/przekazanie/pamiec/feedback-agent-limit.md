---
name: feedback-agent-limit
description: Run 3-4 agents at once on Sonnet (type wykonawca); agreed 2026-12-24 after usage limits, replaces the earlier 12
metadata:
  type: feedback
---

Run at most 3-4 agents at once, as agent type `wykonawca` (.claude/agents/wykonawca.md, Sonnet). Agreed with the user on 2026-12-24.

**Why:** with more agents on Opus the 5-hour usage limit was hit twice; the earlier permission for 12 is superseded.
**How to apply:** queue the rest, resume an existing role agent with SendMessage when the user names it. The machine has 20 GB RAM. See [[feedback-agents-split-for-buildings]].
