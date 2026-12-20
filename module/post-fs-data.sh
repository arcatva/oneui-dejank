#!/system/bin/sh
# Before Android starts: what its services read only once, as they start.
MODDIR=${0%/*}
sh "$MODDIR/dejank.sh" early >/dev/null 2>&1
