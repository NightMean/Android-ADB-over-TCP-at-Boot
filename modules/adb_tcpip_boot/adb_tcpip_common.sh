#!/system/bin/sh
ADB_TCP_PORT=5555
ADB_TCP_DESCRIPTION='Starts authenticated ADB over TCP at boot for Tailscale without Wi-Fi.'
ADB_TCP_DISABLED_KEY=adb_tcp_disabled

set_adb_tcp_status() {
  status_description="$(printf 'Status: %s | %s' "$1" "$ADB_TCP_DESCRIPTION")"
  if ! ksud module config set --temp override.description "$status_description"; then
    echo "WARNING: could not update KernelSU module status"
    return 1
  fi
}

# The boot service and the Action button must not change adbd at the same time.
# The lock is held on this file, so no lock file can be left behind.
open_adb_tcp_lock() {
  exec 9<"$MODDIR/adb_tcpip_common.sh"
}

# Returns 0 when the port is open, 1 when it is closed, 2 when ss failed.
# adbd listens on all addresses, so a loopback listener belongs to another app.
adb_tcp_port_listening() {
  listening_sockets="$(/system/bin/ss -ltn)" || return 2
  printf '%s\n' "$listening_sockets" |
    /system/bin/grep -Ev "(127\.[0-9.]+|\[::1\]|\[::ffff:127\.[0-9.]+\]):$ADB_TCP_PORT[[:space:]]" |
    /system/bin/grep -Eq ":$ADB_TCP_PORT([[:space:]]|$)" || return 1
}

# A closed port is not enough: adbd reads these properties each time it starts,
# so it would open the port again when Android restarts it.
adb_tcp_port_stays_closed() {
  next_port="$(/system/bin/getprop service.adb.tcp.port)"
  [ -n "$next_port" ] || next_port="$(/system/bin/getprop persist.adb.tcp.port)"
  [ "$next_port" != "$ADB_TCP_PORT" ] || return 1
  adb_tcp_port_listening
  [ $? -eq 1 ]
}

adb_tcp_listener_active() {
  [ "$(/system/bin/getprop service.adb.tcp.port)" = "$ADB_TCP_PORT" ] &&
    [ "$(/system/bin/getprop init.svc.adbd)" = "running" ] &&
    adb_tcp_port_listening
}

adb_tcp_disabled_state() {
  module_config="$(ksud module config list 2>/dev/null)" || return 2
  printf '%s\n' "$module_config" | /system/bin/grep -qx "$ADB_TCP_DISABLED_KEY=true"
}

# With an unlocked bootloader, adbd accepts every client unless ro.adb.secure is
# true. These are the values that adbd itself reads as true.
adb_authentication_enabled() {
  case "$(/system/bin/getprop ro.adb.secure)" in
    1|y|yes|on|true) return 0 ;;
    *) return 1 ;;
  esac
}

# Without USB debugging, Android can stop adbd at any time and end the listener.
usb_debugging_enabled() {
  [ "$(/system/bin/settings get global adb_enabled 2>/dev/null)" = "1" ]
}

close_adb_tcp_port() {
  /system/bin/setprop service.adb.tcp.port 0
  if [ "$(/system/bin/getprop service.adb.tcp.port)" != "0" ]; then
    echo "ERROR: could not clear service.adb.tcp.port"
    return 1
  fi

  # Start adbd again if it was in use, so that USB debugging keeps working.
  adbd_state="$(/system/bin/getprop init.svc.adbd)"
  /system/bin/stop adbd
  case "$adbd_state" in
    running|restarting) /system/bin/start adbd ;;
    # Android can be restarting adbd now, and the stop above cancels its start.
    *) usb_debugging_enabled && /system/bin/start adbd ;;
  esac

  # adbd opens its default port 5555 when USB is not available, even if the port
  # property is 0. Accept the port as closed only after it stays closed.
  attempt=0
  closed_checks=0
  while [ "$attempt" -lt 10 ]; do
    /system/bin/sleep 1
    adb_tcp_port_listening
    if [ $? -eq 1 ]; then
      closed_checks=$((closed_checks + 1))
      [ "$closed_checks" -lt 3 ] || return 0
    else
      closed_checks=0
    fi
    attempt=$((attempt + 1))
  done

  echo "WARNING: port $ADB_TCP_PORT did not stay closed; stopping adbd completely"
  /system/bin/stop adbd
  /system/bin/sleep 1
  adb_tcp_port_listening
  [ $? -eq 1 ]
}

disable_adb_tcp_listener() {
  set_adb_tcp_status '⏳ ADB TCP Disabling'
  echo "$(/system/bin/date '+%F %T') disabling ADB TCP on port $ADB_TCP_PORT"
  if close_adb_tcp_port; then
    set_adb_tcp_status '⏸️ ADB TCP Disabled'
    echo "ADB TCP listener is disabled on port $ADB_TCP_PORT"
    return 0
  fi

  set_adb_tcp_status '⚠️ ADB TCP May Still Be Active'
  echo "ERROR: could not confirm that port $ADB_TCP_PORT is closed"
  return 1
}

# Usage: refuse_adb_tcp_listener STATUS REASON
refuse_adb_tcp_listener() {
  echo "ERROR: $2"
  if ! adb_tcp_port_stays_closed && ! close_adb_tcp_port; then
    set_adb_tcp_status '⚠️ ADB TCP May Still Be Active'
    echo "ERROR: could not confirm that port $ADB_TCP_PORT is closed"
    return 1
  fi
  set_adb_tcp_status "$1"
  return 1
}

ensure_adb_tcp_listener() {
  if ! adb_authentication_enabled; then
    refuse_adb_tcp_listener '⛔ ADB Authentication Is Off' \
      "this system does not require ADB key approval (ro.adb.secure), so the port stays closed"
    return 1
  fi
  if ! usb_debugging_enabled; then
    refuse_adb_tcp_listener '⚠️ Turn On USB Debugging' \
      "USB debugging is off. Turn it on in Developer options, then tap Action"
    return 1
  fi

  if adb_tcp_listener_active; then
    set_adb_tcp_status '✅ ADB TCP Active'
    echo "ADB TCP listener is active on port $ADB_TCP_PORT"
    return 0
  fi

  set_adb_tcp_status '⏳ ADB TCP Starting'
  echo "$(/system/bin/date '+%F %T') starting ADB TCP listener"
  /system/bin/setprop service.adb.tcp.port "$ADB_TCP_PORT"
  if [ "$(/system/bin/getprop service.adb.tcp.port)" != "$ADB_TCP_PORT" ]; then
    set_adb_tcp_status '⚠️ ADB TCP Not Confirmed'
    echo "ERROR: could not set service.adb.tcp.port"
    return 1
  fi

  /system/bin/stop adbd
  /system/bin/start adbd
  attempt=0
  while [ "$attempt" -lt 20 ]; do
    if adb_tcp_listener_active; then
      set_adb_tcp_status '✅ ADB TCP Active'
      echo "ADB TCP listener is active on port $ADB_TCP_PORT"
      return 0
    fi
    /system/bin/sleep 1
    attempt=$((attempt + 1))
  done

  set_adb_tcp_status '⚠️ ADB TCP Not Confirmed'
  echo "ERROR: adbd did not listen on port $ADB_TCP_PORT"
  return 1
}
