#!/bin/bash
# partia.sh a,b,c: eksport, import, render z gry, arkusz.
S=/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad
cd /home/bartevsz/echoes-of-astoria
TRIES=33 $S/npc_nowi/wait.sh timeout 600 blender -b --factory-startup --python assets/blender/generate_npc_folk.py -- --only $1 2>&1 | grep -E "brak|TRIS|Traceback|Error:|File \"/home"
HOME=$S/godot_home TRIES=33 $S/npc_nowi/wait.sh timeout 400 godot --headless --path . --import 2>&1 | grep -E "brak|SCRIPT ERROR|SHADER"
CHARS=$1 HOME=$S/godot_home TRIES=33 $S/npc_nowi/wait.sh timeout 400 godot --path . --resolution 1200x900 -s $S/npc_nowi/partia.gd 2>&1 | grep -E -A2 "brak|^OK|SCRIPT|SHADER|named bind" | head -12
python3 -B $S/npc_nowi/arkusz.py $1 && echo ARKUSZ $1
