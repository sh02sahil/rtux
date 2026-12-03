#!/bin/bash
# uninstall.sh — reverse everything install.sh / setup-zram.sh / setup-hotkey.sh
# / install-extension.sh put in place. Run as root:  sudo ./uninstall.sh
#
# Deliberately NOT `set -e`: we want to remove as much as possible even if one
# step (say, a per-user gsettings call) fails.
set -uo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "error: run as root:  sudo ./uninstall.sh"
    exit 1
fi

USER_NAME="${SUDO_USER:-}"

# Run a command inside the graphical user's session (for gsettings, which needs
# their D-Bus session bus).
run_user() {
    [[ -n "$USER_NAME" ]] || return 0
    local uid
    uid=$(id -u "$USER_NAME")
    sudo -u "$USER_NAME" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" "$@"
}

# Drop an entry from a gsettings string-array, handling only/first/middle/last.
strip_from_list() {
    sed -e "s#'$1', ##" -e "s#, '$1'##" -e "s#'$1'##"
}

echo "== stopping + removing the service =="
systemctl disable --now rtux.service 2>/dev/null
# Socket after the service: with Requires=pressured.socket, taking the socket
# down first can bring the service with it and muddy the disable above.
systemctl disable --now pressured.socket 2>/dev/null
rm -f /etc/systemd/system/rtux.service
rm -f /etc/systemd/system/rtux.service.d/50-precipice.conf
rm -f /etc/systemd/system/rtux.service.d/60-never-pause.conf
rmdir --ignore-fail-on-non-empty /etc/systemd/system/rtux.service.d 2>/dev/null || true
rm -f /etc/systemd/system/pressured.socket
rm -f /etc/systemd/system/pressured.socket.d/50-user-acl.conf
rmdir --ignore-fail-on-non-empty /etc/systemd/system/pressured.socket.d 2>/dev/null || true
rm -f /run/pressured.sock
rm -f /etc/systemd/system/user@.service.d/50-pressured-oomd.conf
rmdir --ignore-fail-on-non-empty /etc/systemd/system/user@.service.d 2>/dev/null || true
systemctl daemon-reload
systemctl reset-failed rtux.service 2>/dev/null || true

echo "== socket group =="
# Left in place on purpose. groupdel would fail anyway while it is anyone's
# supplementary group, and removing a group whose gid may have landed on files
# elsewhere is a worse outcome than leaving an empty one behind.
if getent group pressured >/dev/null; then
    echo "  group 'pressured' left in place (harmless; remove with: sudo groupdel pressured)"
fi

echo "== removing binaries + desktop file =="
rm -f /usr/local/bin/pressured /usr/local/bin/pressured-hud /usr/local/bin/pressured-tray
rm -f /usr/share/applications/dev.pressured.Hud.desktop

if [[ -n "$USER_NAME" ]]; then
    UHOME=$(getent passwd "$USER_NAME" | cut -d: -f6)
    echo "== removing per-user bits for $USER_NAME =="
    rm -f "$UHOME/.config/autostart/pressured-tray.desktop"

    # Hotkey binding
    SCHEMA="org.gnome.settings-daemon.plugins.media-keys"
    CK="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/pressured/"
    cur=$(run_user gsettings get "$SCHEMA" custom-keybindings 2>/dev/null || echo "")
    if [[ "$cur" == *"$CK"* ]]; then
        new=$(printf '%s' "$cur" | strip_from_list "$CK")
        run_user gsettings set "$SCHEMA" custom-keybindings "$new"
        echo "  removed Ctrl+Alt+P binding"
    fi

    # GNOME Shell extension (staged files + enabled list)
    UUID="rtux@justinstimatze.com"
    ecur=$(run_user gsettings get org.gnome.shell enabled-extensions 2>/dev/null || echo "")
    if [[ "$ecur" == *"$UUID"* ]]; then
        enew=$(printf '%s' "$ecur" | strip_from_list "$UUID")
        run_user gsettings set org.gnome.shell enabled-extensions "$enew"
    fi
    rm -rf "$UHOME/.local/share/gnome-shell/extensions/$UUID"
    echo "  removed the top-bar extension (gone at next login)"
fi

echo "== zram =="
if swapon --show=NAME --noheadings 2>/dev/null | grep -q '^/dev/zram'; then
    swapoff /dev/zram0 2>/dev/null || true
fi
rm -f /etc/systemd/zram-generator.conf /etc/sysctl.d/99-zram.conf
systemctl daemon-reload
echo "  removed zram config + tuning (the package is left installed —"
echo "  remove it with your package manager if you like)"

echo
echo "Done. rtux is removed."
echo "Note: any memory.min limits the daemon set on cgroups clear on the next reboot."
