#!/usr/bin/env bash
# desk.sh: a GNOME desktop of its own on the hidden display :121, shut off from the real one. To see what windows, Alt+Tab and the pointer do. Runs until killed.
D=:121
pgrep -f "Xvfb $D" >/dev/null || { Xvfb $D -screen 0 2560x1440x24 +extension GLX >/dev/null 2>&1 & sleep 1; }
H="$PWD/build/deskhome"; mkdir -p "$H/run" "$H/x"; chmod 700 "$H/run"
exec bwrap --dev-bind / / --dev /dev --tmpfs /tmp/.X11-unix --bind /tmp/.X11-unix/X${D#:} /tmp/.X11-unix/X${D#:} --tmpfs /run/user/$UID --tmpfs /run/dbus --unshare-net --die-with-parent \
 --unsetenv XAUTHORITY --unsetenv DBUS_SESSION_BUS_ADDRESS --unsetenv WAYLAND_DISPLAY --unsetenv SESSION_MANAGER --unsetenv GNOME_SETUP_DISPLAY --setenv DISPLAY $D --setenv HOME "$H" --setenv XDG_RUNTIME_DIR "$H/run" --setenv XDG_CONFIG_HOME "$H/x" --setenv LIBGL_ALWAYS_SOFTWARE 1 --setenv XDG_SESSION_TYPE x11 \
 dbus-run-session bash "$PWD/tests/live/desk_in.sh"
