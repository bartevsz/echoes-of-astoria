#!/bin/bash
# Czekaj, aż MemAvailable > 4 GB, potem uruchom polecenie z niskim priorytetem.
for i in $(seq 1 ${TRIES:-110}); do a=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo); [ $a -gt 3600 ] && break; sleep 5; done
a=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
[ $a -gt 3600 ] || { echo "brak pamieci: $a MB"; exit 75; }
echo "start przy $a MB"
exec nice -n 15 "$@"
