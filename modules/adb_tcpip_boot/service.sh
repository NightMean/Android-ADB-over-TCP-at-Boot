#!/system/bin/sh
MODDIR=${0%/*}
. "$MODDIR/adb_tcpip_common.sh" || exit 1

# Android starts or stops adbd to match the debugging settings during boot, so
# wait until that is finished. An update can make the first boot take minutes.
wait_for_boot() {
  attempt=0
  while [ "$(/system/bin/getprop sys.boot_completed)" != "1" ]; do
    [ "$attempt" -lt 900 ] || return 1
    /system/bin/sleep 1
    attempt=$((attempt + 1))
  done
}

start_at_boot() {
  if ! wait_for_boot; then
    set_adb_tcp_status '⚠️ ADB TCP Not Confirmed'
    echo "ERROR: Android did not finish booting in 15 minutes"
    return 1
  fi

  open_adb_tcp_lock
  if ! /system/bin/flock 9; then
    set_adb_tcp_status '⚠️ ADB TCP Not Confirmed'
    echo "ERROR: could not lock the ADB TCP state"
    return 1
  fi

  adb_tcp_disabled_state
  case $? in
    0)
      if adb_tcp_port_stays_closed; then
        set_adb_tcp_status '⏸️ ADB TCP Disabled'
        echo "ADB TCP is disabled and port $ADB_TCP_PORT is closed"
      else
        disable_adb_tcp_listener
      fi
      ;;
    1) ensure_adb_tcp_listener ;;
    *)
      set_adb_tcp_status '⚠️ ADB TCP Not Confirmed'
      echo "ERROR: could not read the saved ADB TCP state"
      return 1
      ;;
  esac
}

# The log stays in the module folder because only root can write there.
# KernelSU can run this script twice in one boot. Append, so that the second run
# does not write over the first one.
LOG="$MODDIR/boot.log"
( : > "$LOG" ) 2>/dev/null || LOG=/dev/null
start_at_boot >> "$LOG" 2>&1
