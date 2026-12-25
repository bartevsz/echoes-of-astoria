for i in $(seq 1 1440); do m=$(awk '/MemAvailable/{print $2}' /proc/meminfo); [ $m -gt 3600000 ] && exit 0; sleep 5; done; echo "MAŁO PAMIĘCI: $m kB"; exit 1
