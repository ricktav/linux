#!/bin/sh
# m8census.sh: step the M8 rails and reset by hand (D2207 registers via pmicpeek) while the
# observe-only debug driver logs UART8, and record at every step:
#   - the input level (bit 0) of all 184 AP GPIO pins, the full config of pins 52 and 120-127
#   - the D2207 GPIO input levels 0x63-0x65 (line 0 = reset pad, line 15 = 'oscar' event)
#   - UART8's rx/fe/brk/oe counters (/proc/tty/driver/s3c2410_serial, port 1)
#   - battery current_now (5 x 1 s average)
# Pins whose level changes with the M8 rails are wired to the M8 (or powered from its rails).
# Needs: /tmp/pmicpeek.ko, /tmp/apple-oscar-dbg-observe.ko, busybox devmem. Run as root.
P=/tmp/pmicpeek.ko; K=/tmp/apple-oscar-dbg-observe.ko; OUT=/tmp/m8census; mkdir -p $OUT
# dmesg is never cleared: the observe driver's rx dump has to survive until the end
r() { insmod $P reg=$1 count=${2:-1} 2>/dev/null; dmesg | grep 'pmicpeek: 0x' | tail -${2:-1} | sed -n 's/.*pmicpeek: \(0x[0-9a-f]*\) = \(0x[0-9a-f]*\).*/\1=\2/p' | tr '\n' ' '; }
rv() { r $1 | sed 's/.*=//; s/ //g'; }
w() { insmod $P reg=$1 write=$2 count=1 2>/dev/null; }
bat() { f=$(ls /sys/class/power_supply/*/current_now 2>/dev/null | head -1); [ -n "$f" ] || { echo none; return; }
  s=0; for i in 1 2 3 4 5; do s=$((s + $(cat $f))); sleep 1; done; echo "$((s / 5)) uA ($f)"; }
snap() {  # $1 step name
  n=$1; : > $OUT/$n.pins
  i=0; while [ $i -lt 184 ]; do
    v=$(devmem $(printf 0x%x $((0x20e300000 + i * 4))) 32); echo "$i $((v & 1)) $v" >> $OUT/$n.pins; i=$((i + 1))
  done
  {
    echo "== $n  t=$(cut -d' ' -f1 /proc/uptime)"
    echo "pmic 0x82,0x85: $(r 0x82) $(r 0x85)  gpio0 cfg: $(r 0x400)  levels 0x63-0x65: $(r 0x63 3)"
    echo "pins 52,120-127: $(awk '$1==52||($1>=120&&$1<=127){printf "%s=%s ", $1, $3}' $OUT/$n.pins)"
    echo "uart8: $(grep '^1:' /proc/tty/driver/s3c2410_serial)"
    echo "battery: $(bat)"
  } | tee -a $OUT/log.txt
}
diffp() { echo "-- level changes $1 -> $2:"; awk 'NR==FNR{l[$1]=$2; c[$1]=$3; next} l[$1]!=$2{print "   pin " $1 ": " l[$1] " -> " $2 "  (" c[$1] " -> " $3 ")"}' $OUT/$1.pins $OUT/$2.pins | tee -a $OUT/log.txt; }

mount -t debugfs none /sys/kernel/debug 2>/dev/null
rmmod apple_oscar 2>/dev/null; rmmod apple_oscar_dbg 2>/dev/null; sleep 1
# everything off, reset asserted (low), 5 s
w 0x85 $(( $(rv 0x85) & ~0x24 )); w 0x82 $(( $(rv 0x82) & ~0x08 ))
G=$(( $(rv 0x400) & 0x1d )); w 0x400 $G; sleep 5
insmod $K dbg_observe=1; sleep 1
snap s0-off
w 0x85 $(( $(rv 0x85) | 0x04 )); sleep 1; snap s1-power1;  diffp s0-off s1-power1
w 0x85 $(( $(rv 0x85) | 0x20 )); sleep 1; snap s2-power2;  diffp s1-power1 s2-power2
w 0x82 $(( $(rv 0x82) | 0x08 )); sleep 1; snap s3-sensors; diffp s2-power2 s3-sensors
w 0x400 $(( G | 0x02 ));          sleep 3; snap s4-release; diffp s3-sensors s4-release
w 0x400 $(( G | 0x60 ));          sleep 3; snap s5-input;   diffp s4-release s5-input
# (core-rail-only step dropped: iOS never powers VddCore without VddIO)
w 0x400 $G; w 0x85 $(( $(rv 0x85) & ~0x24 )); w 0x82 $(( $(rv 0x82) & ~0x08 )); sleep 5
dmesg | grep -iE "oscar" > $OUT/dmesg.txt
echo "logs in $OUT (dmesg rx dump in $OUT/dmesg.txt)"; rmmod apple_oscar_dbg
