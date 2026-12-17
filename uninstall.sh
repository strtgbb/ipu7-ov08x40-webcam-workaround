#!/usr/bin/env bash
# Removes the IPU7 / OV08F4 webcam workaround (does not uninstall apt packages).
# Usage: sudo ./uninstall.sh
set -Eeuo pipefail
umask 022

RELAY_DEST="${RELAY_DEST:-/usr/local/sbin/v4l2-camera-relay}"
CONF_DEST="${CONF_DEST:-/etc/v4l2-relayd.d/ipu7.conf}"
DROPIN_DIR="${DROPIN_DIR:-/etc/systemd/system/v4l2-relayd@.service.d}"
MODULES_LOAD_DEST="${MODULES_LOAD_DEST:-/etc/modules-load.d/v4l2loopback.conf}"
MODPROBE_DEST="${MODPROBE_DEST:-/etc/modprobe.d/v4l2loopback-ipu7.conf}"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run with sudo" >&2
  exit 1
fi

rm -f "$RELAY_DEST" "$CONF_DEST" "$DROPIN_DIR/relay.conf" "$DROPIN_DIR/dma-heap.conf" \
  "$MODULES_LOAD_DEST" "$MODPROBE_DEST"
rmdir --ignore-fail-on-non-empty "$DROPIN_DIR"
systemctl daemon-reload
systemctl restart v4l2-relayd
echo "OK: workaround removed (v4l2-relayd is back to its default configuration)."
echo "Note: v4l2loopback stays loaded until reboot or 'rmmod v4l2loopback'."
echo "To go back to the PipeWire stack: sudo apt install pipewire-libcamera"
