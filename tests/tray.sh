#!/bin/sh
# Isolated bus and disposable config. Check registration, not a live desktop.
set -eu
desktop-file-validate packaging/knurl.desktop
if ldd ./knurl | grep -E 'libgtk|ayatana|wgpu'; then exit 1; fi
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
export HOME="$d" XDG_CONFIG_HOME="$d/config" TMPDIR="$d" NO_AT_BRIDGE=1
if DISPLAY='' WAYLAND_DISPLAY='' ./knurl desktop; then exit 1; fi
dbus-run-session -- xvfb-run -a sh -ec '
    ./knurl desktop &
    pid=$!
    trap "kill $pid 2>/dev/null || :" EXIT
    for i in $(seq 1 50); do
        kill -0 "$pid"
        for name in $(gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
            --method org.freedesktop.DBus.ListNames | grep -Eo ":1[.][0-9]+"); do
            if gdbus introspect --session --dest "$name" --object-path /org/ayatana/NotificationItem/knurl \
                2>/dev/null | grep -q "interface org.kde.StatusNotifierItem"; then
                kill -TERM "$pid"
                wait "$pid"
                trap - EXIT
                exit 0
            fi
        done
        sleep .1
    done
    exit 1
'
test ! -e "$XDG_CONFIG_HOME/knurl/config.json"
test ! -e "$XDG_CONFIG_HOME/autostart/knurl.desktop"
echo "Optional Linux tray registered on a private bus; login and profile untouched"
