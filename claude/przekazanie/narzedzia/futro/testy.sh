#!/bin/bash
# po kolei, jeden Godot naraz, start przy > 3,5 GB
S=/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad
cd /home/bartevsz/echoes-of-astoria
for t in "$@"; do
  until [ "$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)" -gt 3600 ]; do sleep 10; done
  L=$S/futro/$t.log
  SUITE=res://tests/$t.gd HOME=$S/godot_home nice -n 15 timeout 900 godot --headless --path . -s $S/run_part.gd > $L 2>&1
  echo "== $t kod $? : $(grep testów $L)"
  grep -A8 -E "^  FAIL" $L | grep -vE "  ok|WARN|push_warn|user_sculpt|GDScript" | head -14
  grep -A2 "SCRIPT ERROR" $L | grep -E "at: .*(vfx|wildlife|fur)" | sort | uniq -c | head -5
done
