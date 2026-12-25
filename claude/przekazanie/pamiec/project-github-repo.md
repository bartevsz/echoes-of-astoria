---
name: project-github-repo
description: Private GitHub repo with branches robocze (project) and gra (Windows 1080p export); how to commit and release
metadata:
  type: project
---
Since 2026-12-25: github.com/bartevsz/echoes-of-astoria, private. `robocze` = working files (default), `gra` = exported game only. Worktrees: ~/echoes-eksport (clean export copy), ~/echoes-gra. Instructions: claude/github.md.
**Why:** the user edits from several devices and wants a ready game on its own branch.
**How to apply:** only the coordinator runs git, agents never; commit finished agent work, not half-done files; noreply identity is set in local config; each `gra` version costs ~1.1 GB of LFS quota, so release rarely. Related: [[project-status-doc]], [[feedback-user-scene-edits]]
