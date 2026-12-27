# The module saves its state with "ksud module config", added in KernelSU v3.0.0.
/data/adb/ksud module config --help >/dev/null 2>&1 ||
  abort "! This module needs KernelSU v3.0.0 or later"

case "$(getprop ro.adb.secure)" in
  1|y|yes|on|true) ;;
  *) ui_print "! ADB authentication is off on this system. The module will keep port 5555 closed." ;;
esac
[ "$(settings get global adb_enabled 2>/dev/null)" = "1" ] ||
  ui_print "! Turn on USB debugging before you restart the phone."

# Earlier versions wrote their log here, where ADB users can replace the file.
rm -f /data/local/tmp/adb-tcpip-boot.log

set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
