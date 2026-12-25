---
name: project-test-workflow
description: How to run Echoes of Astoria tests headless (custom GUT-style runner) and the class-cache gotcha
metadata:
  type: project
---
Tests: `HOME=<scratch>/godot_home godot --headless --path . -s res://tests/run_tests.gd`. The runner auto-discovers `tests/test_*.gd`. Suites extend `GutTest` (tests/gut_test.gd, a custom GUT-like base, not the real GUT addon) and get `tree` for scene tests. Exit code 0 means all green. After adding a new `class_name`, run `godot --headless --path . --import` first. Scene tests use `res://scenes/test_stage_1a.tscn`.

**Why:** a new class_name isn't in the global class cache until import runs, and suites then fail to compile.
**How to apply:** run the import and then the full suite after every change. Related: [[project-fresh-start-2026-12-21]].
