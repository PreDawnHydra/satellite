#!/usr/bin/env bash
# The sound device part under Wine, on a sound server of its own with a made-up microphone and made-up speakers. Shut off from the
# desktop: no real sound device, no sound server, no display, no network. usage: voice_wine.sh [command inside]
cd "$(git rev-parse --show-toplevel)"; ROOT="$PWD"; B="$ROOT/build/voice"
if [ -z "$INSIDE" ]; then
  mkdir -p "$B/run"; chmod 700 "$B/run"
  exec timeout 100 bwrap --dev-bind / / --dev /dev --proc /proc --unshare-net --unshare-pid --die-with-parent --tmpfs "/run/user/$UID" --tmpfs /run/dbus --tmpfs /tmp/.X11-unix \
    --unsetenv DISPLAY --unsetenv WAYLAND_DISPLAY --unsetenv DBUS_SESSION_BUS_ADDRESS --unsetenv XAUTHORITY --unsetenv PIPEWIRE_REMOTE --unsetenv PULSE_SERVER --setenv INSIDE 1 "$ROOT/tests/native/voice_wine.sh" "$@"
fi
[ -e /dev/snd ] && { echo "a real sound device is in sight: stopped"; exit 1; }
export XDG_RUNTIME_DIR="/run/user/$UID" XDG_CONFIG_HOME="$B/run/config" XDG_STATE_HOME="$B/run/state" WINEDEBUG=-all WINEPREFIX="$ROOT/tools/wineprefix-voice" WINEDLLOVERRIDES="mscoree,mshtml="
mkdir -p "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"
rate="${SOUND_RATE:-48000}"
cat > "$B/run/server.conf" <<C
context.properties = { core.daemon = true core.name = pipewire-0 default.clock.rate = $rate default.clock.allowed-rates = [ $rate ] }
context.spa-libs = { audio.convert.* = audioconvert/libspa-audioconvert support.* = support/libspa-support }
context.modules = [ { name = libpipewire-module-protocol-native } { name = libpipewire-module-metadata } { name = libpipewire-module-spa-node-factory } { name = libpipewire-module-client-node }
  { name = libpipewire-module-access } { name = libpipewire-module-adapter } { name = libpipewire-module-link-factory } { name = libpipewire-module-session-manager } { name = libpipewire-module-client-device } ]
context.objects = [
  { factory = metadata args = { metadata.name = default } }
  { factory = spa-node-factory args = { factory.name = support.node.driver node.name = Dummy-Driver node.group = pipewire.dummy priority.driver = 20000 } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = test_speakers node.description = "Test speakers" media.class = Audio/Sink audio.position = "FL,FR" object.linger = true } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = test_mic_in node.description = "Into the test microphone" media.class = Audio/Sink audio.position = "FL,FR" object.linger = true } }
]
C
pipewire -c "$B/run/server.conf" >"$B/run/server.txt" 2>&1 & sleep 0.7
dbus-run-session -- wireplumber >"$B/run/plumber.txt" 2>&1 & pipewire-pulse >"$B/run/pulse.txt" 2>&1 & sleep 1.5
export PULSE_SERVER="unix:$XDG_RUNTIME_DIR/pulse/native"
pactl load-module module-remap-source master=test_mic_in.monitor source_name=test_mic source_properties=device.description=TestMicrophone >/dev/null
# On a busy PC the server is not ready at once, and then the test hears nothing.
for _ in $(seq 30); do pactl set-default-sink test_speakers; pactl set-default-source test_mic; sleep 0.3
  [ "$(pactl get-default-source)/$(pactl get-default-sink)" = test_mic/test_speakers ] && READY=1 && break; done; [ -n "$READY" ] || { echo "the test sound server did not start"; exit 1; }
"${@:-bash}"
