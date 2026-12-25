#!/bin/bash
# run.sh <skrypt.gd> [log]: czeka na pamięć, uruchamia Godota z oknem
D=/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/promienie
for i in $(seq 0 80); do a=$(awk '/MemAvail/{print $2}' /proc/meminfo); [ $a -gt 3670000 ] && break; sleep 5; done
[ $a -gt 3670000 ] || { echo "za mało pamięci: $a"; exit 1; }
cd /home/bartevsz/echoes-of-astoria; HOME=$D/../godot_home nice -n 10 timeout ${T:-250} godot --path . --resolution 1920x1080 -s $1 > ${2:-$D/run.log} 2>&1; echo rc=$?; grep -E "SCRIPT|SHADER|at: res|^ERROR" ${2:-$D/run.log} | head -12
