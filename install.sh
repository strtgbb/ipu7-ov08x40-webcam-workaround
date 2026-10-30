#!/usr/bin/env bash
# Installs the IPU7 / OV08F4 webcam workaround (see README.md).
# Usage: sudo ./install.sh [--remove-pipewire-libcamera] [--force]
#   --remove-pipewire-libcamera  uninstall pipewire-libcamera and libspa-0.2-libcamera (prevents PipeWire crashes)
#   --force                      continue even if no IPU7 driver is loaded; overwrite an existing config (saved as .bak)
set -Eeuo pipefail
umask 022

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RELAY_DEST="${RELAY_DEST:-/usr/local/sbin/v4l2-camera-relay}"
CONF_DEST="${CONF_DEST:-/etc/v4l2-relayd.d/ipu7.conf}"
DROPIN_DIR="${DROPIN_DIR:-/etc/systemd/system/v4l2-relayd@.service.d}"
PACKAGES=(v4l2-relayd v4l2loopback-dkms gstreamer1.0-libcamera gstreamer1.0-plugins-base gstreamer1.0-plugins-good
  python3-gi gir1.2-gstreamer-1.0 python3-numpy)

remove_pw=0
force=0
for arg in "$@"; do
  case "$arg" in
    --remove-pipewire-libcamera) remove_pw=1 ;;
    --force) force=1 ;;
    *) echo "ERROR: unknown option: $arg" >&2; exit 1 ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run with sudo" >&2
  exit 1
fi
command -v apt-get >/dev/null || { echo "ERROR: apt-get not found (Ubuntu/Debian required)" >&2; exit 1; }
for f in v4l2-camera-relay ipu7.conf relay.conf dma-heap.conf; do
  [ -f "$SRC_DIR/$f" ] || { echo "ERROR: missing file: $SRC_DIR/$f" >&2; exit 1; }
done
if [ ! -d /sys/bus/pci/drivers/intel-ipu7 ] && [ "$force" -ne 1 ]; then
  echo "ERROR: intel-ipu7 driver not loaded: this workaround targets IPU7 (Panther Lake) laptops. Use --force to override." >&2
  exit 1
fi

echo "==> Packages"
apt-get install -y "${PACKAGES[@]}"

echo "==> Relay and configuration"
install -D -m 0755 "$SRC_DIR/v4l2-camera-relay" "$RELAY_DEST"
if [ -e "$CONF_DEST" ] && ! cmp -s "$SRC_DIR/ipu7.conf" "$CONF_DEST"; then
  if [ "$force" -eq 1 ]; then
    cp -p "$CONF_DEST" "$CONF_DEST.bak"
    echo "    previous config saved as $CONF_DEST.bak"
  else
    echo "ERROR: $CONF_DEST already exists and differs; rerun with --force (saved as .bak)" >&2
    exit 1
  fi
fi
install -D -m 0644 "$SRC_DIR/ipu7.conf" "$CONF_DEST"
install -D -m 0644 "$SRC_DIR/relay.conf" "$DROPIN_DIR/relay.conf"
install -D -m 0644 "$SRC_DIR/dma-heap.conf" "$DROPIN_DIR/dma-heap.conf"

if [ "$remove_pw" -eq 1 ]; then
  echo "==> Removing pipewire-libcamera"
  apt-get remove -y pipewire-libcamera libspa-0.2-libcamera
else
  echo "NOTE: without --remove-pipewire-libcamera, PipeWire may crash (libcamera abort) if an app uses the camera through PipeWire."
fi

echo "==> v4l2loopback device and service"
if ! grep -qsx 'Virtual Camera' /sys/devices/virtual/video4linux/*/name; then
  modprobe v4l2loopback exclusive_caps=1 card_label="Virtual Camera"
fi
systemctl daemon-reload
systemctl restart v4l2-relayd

sleep 2
if ! systemctl is-active --quiet v4l2-relayd@ipu7; then
  echo "ERROR: v4l2-relayd@ipu7 is not active; see: journalctl -u v4l2-relayd@ipu7 -b" >&2
  exit 1
fi
echo "OK: 'Virtual Camera' is available (the real camera only starts when an application opens it)."
