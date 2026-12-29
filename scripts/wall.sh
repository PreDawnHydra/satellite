# Sourced: sets WALL, the command prefix that shuts a program off from the real desktop. Needs $DISP, the hidden display.
# The X server also listens on a socket without a file, which only a network of its own keeps out. Test copies talk to each
# other, so they share one (no internet), held open by a sleeping process.
wall_net() { pgrep -u "$UID" -f "^sleep 98765432$" | head -1; }
[ -n "$(wall_net)" ] || { (setsid bwrap --dev-bind / / --unshare-user --unshare-net sleep 98765432 >/dev/null 2>&1 &); for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.1; [ -n "$(wall_net)" ] && break; done; }
WALL=(nsenter --preserve-credentials -U -n -t "$(wall_net)" bwrap --dev-bind / / --dev /dev --dev-bind /dev/shm /dev/shm)
for d in /dev/dri /dev/nvidia*; do [ -e "$d" ] && WALL+=(--dev-bind "$d" "$d"); done
WALL+=(--tmpfs /tmp/.X11-unix --bind "/tmp/.X11-unix/X${DISP#:}" "/tmp/.X11-unix/X${DISP#:}" --tmpfs "/run/user/$UID" --tmpfs /run/dbus
  --unsetenv XAUTHORITY --unsetenv DBUS_SESSION_BUS_ADDRESS --unsetenv WAYLAND_DISPLAY --unsetenv SESSION_MANAGER --setenv DISPLAY "$DISP")
