# started by desk.sh
export DBUS_SYSTEM_BUS_ADDRESS=$(dbus-daemon --session --fork --print-address)
exec gnome-shell --x11 --sm-disable
