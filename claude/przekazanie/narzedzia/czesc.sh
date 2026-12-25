#!/bin/bash
# czesc.sh <n części> <suite> [linie]: jak part.sh, ale każdy przebieg ma własny katalog logów (nic nie trzeba kasować)
S=$(dirname "$0"); L=$(mktemp -d "$S/logi_XXXXXX"); cd /home/bartevsz/echoes-of-astoria
for i in $(seq 0 $(($1-1))); do PART=$i/$1 SUITE=res://tests/$2.gd HOME=$S/godot_home timeout 170 nice -n 15 godot --headless --path . -s $S/run_part.gd > $L/$2.p$i.log 2>&1 & done; wait
for i in $(seq 0 $(($1-1))); do grep -A8 -E "FAIL|Parse Error|SCRIPT ERROR" $L/$2.p$i.log | grep -vE "WARN|push_warn|GDScript|user_sculpt|  ok" | head -${3:-16}; grep -q "testów" $L/$2.p$i.log || echo "$2 część $i: PRZERWANA"; done
cat $L/$2.p*.log | grep testów | awk -F'[/ ]' -v n=$2 '{a+=$1;b+=$2} END{print n": "a"/"b" OK"}'
