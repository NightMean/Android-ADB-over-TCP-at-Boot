#!/system/bin/sh
MODDIR=${MODDIR:-${0%/*}}
. "$MODDIR/adb_tcpip_common.sh" || exit 1

# When Action runs over ADB, stopping adbd closes the output of this script. Do
# not let the next message end the script before it has finished.
trap '' PIPE HUP

open_adb_tcp_lock
if ! /system/bin/flock -n 9; then
  echo "ADB TCP is still changing. Wait 30 seconds, then tap Action again."
  exit 1
fi

adb_tcp_disabled_state
config_status=$?
adb_tcp_port_listening
port_status=$?

if [ "$config_status" -eq 0 ]; then
  if ! ksud module config delete "$ADB_TCP_DISABLED_KEY"; then
    echo "ERROR: could not save the enabled state"
    exit 1
  fi
  echo "Enabling ADB TCP. This can restart adbd and disconnect active ADB sessions."
elif [ "$config_status" -ne 1 ]; then
  echo "ERROR: could not read the saved state. Nothing was changed."
  echo "To close the port, disable this module in KernelSU Manager and restart the phone."
  exit 1
elif [ "$port_status" -eq 1 ]; then
  echo "ADB TCP is enabled but not running. Trying to start it again."
else
  echo "Disabling ADB TCP. Active ADB sessions will disconnect."
  # Save first, so that an interrupted Action stays off after a reboot. Close
  # the port also when the save fails.
  ksud module config set "$ADB_TCP_DISABLED_KEY" true
  save_status=$?
  disable_adb_tcp_listener
  close_status=$?
  if [ "$save_status" -ne 0 ]; then
    echo "ERROR: could not save the disabled state. ADB TCP will start again after a reboot."
    echo "To keep it off, disable this module in KernelSU Manager."
    exit 1
  fi
  [ "$close_status" -eq 0 ] || exit 1
  echo "ADB TCP will stay off after reboot. Tap Action again to enable it."
  exit 0
fi

ensure_adb_tcp_listener || exit 1
echo "ADB TCP is enabled. Tap Action again to disable it."
