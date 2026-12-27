#!/system/bin/sh
# KernelSU runs this script during the next boot. After a full reboot the port
# property is already empty and Android controls adbd. After a soft reboot the
# old listener can still be running.
if [ "$(/system/bin/getprop service.adb.tcp.port)" = "5555" ]; then
  /system/bin/setprop service.adb.tcp.port 0
  adbd_state="$(/system/bin/getprop init.svc.adbd)"
  /system/bin/stop adbd
  case "$adbd_state" in
    running|restarting) /system/bin/start adbd ;;
  esac
fi
