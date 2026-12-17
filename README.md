# Webcam workaround for Intel IPU7 + OmniVision OV08F4 laptops (Ubuntu 26.04)

Makes the built-in webcam usable in video calls on laptops such as the **Dell XPS 14 DA14260** and
**Dell XPS 16 DA16260** (Panther Lake, IPU7, sensor `OVTI08F4` / `ov08x40`) under Ubuntu 26.04,
until the upstream fixes land.
It exposes the camera as a regular V4L2 device named **"Virtual Camera"** (v4l2loopback), started only
when an application opens it.

> **Status** — **Original project** verified on: Dell XPS 14 DA14260, BIOS 1.8.2, Ubuntu 26.04.1, kernel 7.0.0-42-generic,
> libcamera 0.7.0-1ubuntu2, with **Brave and Chromium (snap)** (`getUserMedia`:
> 1280x720@30, successive open/close cycles at ~0.9 s each, also after long idle periods);
> and **this fork** verified on Dell XPS 16 DA16260 (IPU7 `8086:b05d`, subsystem `1028:0dba`), Ubuntu 26.04.1, kernel
> 7.0.0-48-generic, with **Zoom**. **Firefox** also works after a reboot.
> No real video-call service (Meet/Teams/Zoom)
> has been tested yet. Use at your own risk, read the scripts first (they run as root).

## The problem (three upstream issues)

1. **ov08x40 binned mode 1928x1088 is broken on IPU7** (data up to 65535 on 10-bit samples, ~3.6 fps,
   `error group 3 code 18` in the kernel log). libcamera picks the smallest sensor mode that fits the
   request, so any request <= 1080p (all browsers) uses it. Patch proposed upstream, not merged:
   [LP #2172303](https://bugs.launchpad.net/ubuntu/+source/linux/+bug/2172303).
2. **libcamera 0.7.0 aborts on these corrupt frames** (`SwStatsCpu::processBayerFrame2`,
   `std::array<unsigned,64>` out of range), which kills the `pipewire` process.
3. **`v4l2-relayd` + `libcamerasrc` does not work** with libcamera 0.7.0
   ([LP #2172582](https://bugs.launchpad.net/ubuntu/+source/linux/+bug/2172582)).

Other known limitations: image rotated by 180 degrees, green cast (no `ov08x40` tuning in libcamera 0.7.0).

## What this does

- Forces the **full sensor mode (3848x2176)**, downscales to 1280x720, rotates by 180 degrees.
- Replaces the `ExecStart` of `v4l2-relayd@.service` by `v4l2-camera-relay`, a ~240-line Python relay:
  - the capture runs in a **fresh `gst-launch-1.0 libcamerasrc ...` process per session**
    (libcamera cannot be restarted several times in one process: no more frames or another `abort()`);
  - the output `appsrc` **timestamps frames itself**. `v4l2-relayd` sets the input pipeline base time to
    the relay's own age while `libcamerasrc` timestamps start at 0: measured delay before the first
    image = ~1 s + 0.2 s per second of relay uptime, pipeline running ~5x too fast to catch up;
  - clients are detected with the same `V4L2_EVENT_PRI_CLIENT_USAGE` event as `v4l2-relayd`;
  - a small **gray-world white balance** on the chroma fixes most of the green cast (`AWB=0` disables it).
- Adds a systemd drop-in allowing `/dev/dma_heap` (`DeviceAllow=char-dma_heap rw`): the service's
  `DevicePolicy=closed` otherwise makes libcamera log `Could not open any dma-buf provider`, disable
  its software ISP and fail format negotiation.
- Loads `v4l2loopback` at every boot with the right options (`/etc/modules-load.d/v4l2loopback.conf`
  + `/etc/modprobe.d/v4l2loopback-ipu7.conf`), so the device also exists after a reboot.
- Optionally removes `pipewire-libcamera` so PipeWire never starts the libcamera pipeline.

Other pitfalls handled in `ipu7.conf`: `v4l2-relayd` cannot parse a bare caps string at the end of a
pipeline (`no element "video"`), hence `capsfilter caps=...`.

## Install

```bash
sudo ./install.sh --remove-pipewire-libcamera
```

It installs `v4l2-relayd gstreamer1.0-libcamera gstreamer1.0-plugins-base
gstreamer1.0-plugins-good python3-gi gir1.2-gstreamer-1.0 python3-numpy` (v4l2loopback ships with
the kernel modules — deliberately no `v4l2loopback-dkms`: it builds an unsigned copy that breaks
Secure Boot and kernel upgrades), copies the relay to `/usr/local/sbin`, the config to
`/etc/v4l2-relayd.d/ipu7.conf`, two systemd drop-ins to `/etc/systemd/system/v4l2-relayd@.service.d/`
and the persistence files to `/etc/modules-load.d/` and `/etc/modprobe.d/`, loads `v4l2loopback` and
restarts the service.
Use `--force` to overwrite an existing `ipu7.conf` (saved as `.bak`) or to proceed without a detected
`intel-ipu7` driver. Snap browsers need the `camera` interface connected (default).

Check:

```bash
systemctl status v4l2-relayd@ipu7
v4l2-ctl --list-devices          # "Virtual Camera" -> /dev/videoN
journalctl -u v4l2-relayd@ipu7 -f   # "relay: session started" when an app opens the camera
```

In your application, choose **"Virtual Camera"**. The picture stays black for ~1 s when the camera starts.

## Tuning

Edit `/etc/v4l2-relayd.d/ipu7.conf`, then `sudo systemctl restart v4l2-relayd`:

- upright picture instead of rotated: remove `videoflip method=rotate-180 !` from `VIDEOSRC`;
- other output size: change `width/height` in `VIDEOSRC` **and** `WIDTH`/`HEIGHT` (keep the full-mode
  capture 3848x2176; never request <= 1928x1088 from libcamera);
- other sensor or lane configuration: adapt the capture size to the full mode of your sensor;
- disable the white balance: uncomment `AWB=0`.

## Uninstall

```bash
sudo ./uninstall.sh
sudo apt install pipewire-libcamera   # if you removed it
```

## Security notes

- The relay runs as root inside the hardened `v4l2-relayd@.service` sandbox (no network, no `/home`,
  empty capability set, closed device policy). Only `char-dma_heap` was added (root-only device).
- The loopback device is readable by any process allowed to open `/dev/video*` (same as any webcam).
- No network socket is opened by the relay (the service runs with `PrivateNetwork=yes`).

## Known limitations

- ~1 s of black image at every camera start; apps that reopen the camera repeatedly (e.g. toggling a
  background blur) pay this each time.
- Frame rate is limited by the sensor's full mode (~28.6 fps native, output 30 fps).
- White balance is a simple gray-world: very colourful scenes are corrected within +-12 only.
- Firefox untested (it prefers the PipeWire camera portal; `media.webrtc.camera.allow-pipewire=false`
  makes it use V4L2 according to LP #2172582, not verified here).

## When to remove it

Retire this workaround when the fixes land in Ubuntu — subscribe to:

- **LP #2172303** / **LP #2191577** — kernel hides the broken 1928x1088 binned mode (the root cause);
- **LP #2169473** — libcamera tuning/AGC for ov08x40 (removes the grey cast that `AutoLevels`/`SAT`
  patch around, and the residual green tint they cannot reach);
- **LP #2172582** — `v4l2-relayd` + libcamera (only if you prefer `v4l2-relayd` over this relay).

Then remove and go back to the PipeWire stack (which is safe once the binned mode is gone):

```bash
sudo ./uninstall.sh                # also removes the /etc/modules-load.d and /etc/modprobe.d files
sudo apt install pipewire-libcamera
```

Reboot (or `rmmod v4l2loopback`) to drop the Virtual Camera device.
