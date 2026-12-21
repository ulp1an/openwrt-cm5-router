# OpenWrt for Raspberry Pi CM5

<p align="center">
  <img src="docs/banner.png" width="880" alt="OpenWrt for Raspberry Pi CM5 on the Waveshare CM5-DUAL-ETH-MINI. WAN is eth1, LAN is eth0.">
</p>

[![Build](https://img.shields.io/github/actions/workflow/status/ulp1an/openwrt-cm5-router/build.yml?branch=main&label=build)](https://github.com/ulp1an/openwrt-cm5-router/actions/workflows/build.yml)
[![Stable release](https://img.shields.io/github/v/release/ulp1an/openwrt-cm5-router?label=stable)](https://github.com/ulp1an/openwrt-cm5-router/releases/latest)
[![Snapshot](https://img.shields.io/github/v/release/ulp1an/openwrt-cm5-router?include_prereleases&filter=*SNAPSHOT*&display_name=release&label=snapshot&color=orange)](https://github.com/ulp1an/openwrt-cm5-router/releases/tag/v25.12-SNAPSHOT)
[![License](https://img.shields.io/github/license/ulp1an/openwrt-cm5-router)](LICENSE)

OpenWrt image for the **Raspberry Pi CM5** on the **Waveshare CM5 Dual Gigabit Ethernet Mini**, preconfigured as a router for 1000/50 Mbps PPPoE fiber.

## Highlights

1. **Gigabit SQM:** cake keeps latency low while the line is busy.
2. **Tuned for the CM5:** network load is spread over all four cores (IRQ pinning and RPS).
3. **Ready on first boot:** LAN, WAN, DNS, SQM and SSH are preset; you add a password and your PPPoE login.
4. **Auto-built releases:** a daily check builds an image when OpenWrt publishes a new version.
5. **Extras included:** WireGuard, KSMBD, MiniDLNA and Aria2, to set up when you need them.

Measured on a 1000/50 Mbps PPPoE line with SQM on:

| | Download | Upload |
|---|---|---|
| Speed | 936.6 Mbps | 46.8 Mbps |
| Added latency under load | +0 ms | +0 ms |

Bufferbloat grade: **A+**. This is one test on one line; your result depends on your ISP and line.

CPU load on the same line, in a separate test (DHCP WAN, SQM on `eth1`):

| | Download only | Download + upload |
|---|---|---|
| Average speed | 915 Mbps | 897 / 43.5 Mbps |
| Busiest core, average | 39% | 24% |
| Busiest core, one-second peak | 57% | 38% |

## Defaults

| Setting | Value |
|---|---|
| LAN | `eth0`, `10.10.16.1/24`, DHCP `.100`–`.120` |
| WAN | `eth1`, PPPoE on VLAN 35 |
| DNS | `8.8.8.8`, `1.1.1.1` |
| SQM | cake, 950/50 Mbps |
| SSH | LAN only |
| IPv6 | off |
| WiFi | drivers not included |
| Root partition | 2 GiB |
| Included | WireGuard, KSMBD, MiniDLNA, Aria2 + AriaNG, web terminal |

MiniDLNA and Aria2 are off until you enable them in LuCI.

## Install

<p align="center">
  <img src="docs/wiring.png" width="880" alt="Wiring: the ONT goes to WAN (eth1); a PC, or a switch with the other devices, goes to LAN (eth0).">
</p>

1. Download `*-squashfs-factory.img.gz` from the [latest release](https://github.com/ulp1an/openwrt-cm5-router/releases/latest) and write it to the SD card.
2. Connect the PC to `eth0` and the ONT to `eth1`, then power on.
3. Log in with `ssh root@10.10.16.1` (no password yet) and run:

   ```bash
   passwd
   uci set network.wan.username='PPPOE_USERNAME'
   uci set network.wan.password='PPPOE_PASSWORD'
   uci commit network
   ifup wan
   ```

4. Optional, from the PC: log in with a key instead of the password. Dropbear reads `/etc/dropbear/authorized_keys`, not `~/.ssh/authorized_keys`, so `ssh-copy-id` does not work:

   ```bash
   ssh-keygen -t ed25519            # only if ~/.ssh/id_ed25519 does not exist yet
   cat ~/.ssh/id_ed25519.pub | ssh root@10.10.16.1 'cat >> /etc/dropbear/authorized_keys && chmod 600 /etc/dropbear/authorized_keys'
   ```

   The key is kept on sysupgrade, not on a clean install.

> [!TIP]
> After a clean install the router has a new SSH host key and `ssh` refuses to connect with *REMOTE HOST IDENTIFICATION HAS CHANGED*. That is expected: run `ssh-keygen -R 10.10.16.1` on the PC and connect again.

## Upgrade

In LuCI, open **System → Backup / Flash firmware** and flash `*-squashfs-sysupgrade.img.gz` with **Keep settings** checked.

- **Reset to this repo's values:** LAN IP, DHCP pool, WAN VLAN and DNS, SQM, hostname, timezone, SSH interface, aria2 connections, seeding and certificate. Change these in the repo, not in LuCI.
- **Kept:** passwords, PPPoE login, port forwards, firewall rules, static leases, WireGuard, shares.

## USB storage and shares

USB disks are not mounted at a fixed place or shared automatically. The steps below use `/mnt/usb`; run them over SSH.

### 1. Prepare the disk

Check which device the disk is (`sda` below) and what is on it. **This erases everything on the disk.**

```sh
block info | grep sd
printf 'g\nn\n1\n\n\nw\n' | fdisk /dev/sda     # new GPT table with one partition (sda1)
mkfs.ext4 -L usbdata -m 0 /dev/sda1
```

The `fdisk` line is needed when the disk has several partitions (e.g. an old macOS or Windows disk); a disk that already has a single `sda1` can skip it.

ext4 is recommended: aria2 runs as its own user and needs file permissions, and ext4 recovers well after a power cut. The disk is then not readable when plugged straight into Windows; use the share instead.

### 2. Mount it at a fixed place

```sh
uci set fstab.usbdata=mount
uci set fstab.usbdata.uuid="$(block info /dev/sda1 | sed -n 's/.*UUID="\([^"]*\)".*/\1/p')"
uci set fstab.usbdata.target='/mnt/usb'
uci set fstab.usbdata.options='noatime'
uci set fstab.usbdata.enabled='1'
uci commit fstab
mkdir -p /mnt/usb && block mount
df -h /mnt/usb
```

Mounted by UUID, so the disk lands on `/mnt/usb` whatever port it is in. Same as **System → Mount Points** in LuCI.

### 3. Share it (KSMBD)

```sh
uci set ksmbd.usb=share
uci set ksmbd.usb.name='usb'
uci set ksmbd.usb.path='/mnt/usb'
uci set ksmbd.usb.read_only='no'
uci set ksmbd.usb.guest_ok='no'
uci set ksmbd.usb.browseable='yes'
uci set ksmbd.usb.force_root='1'
uci set ksmbd.usb.create_mask='0664'
uci set ksmbd.usb.dir_mask='0775'
uci commit ksmbd
```

The share is also editable under **Services → Network Shares**. Users can only be managed over SSH:

| | |
|---|---|
| Add | `ksmbd.adduser -a <name>` |
| Change password | `ksmbd.adduser -u <name>` |
| Delete | `ksmbd.adduser -d <name>` |

Then run `/etc/init.d/ksmbd restart`. Open the share as `\\10.10.16.1\usb` (Windows) or `smb://10.10.16.1/usb` (Linux). Users are kept on sysupgrade, not on a clean install.

> [!NOTE]
> With **Force Root** on, every user can delete the files aria2 downloads, but **Allowed users** is ignored: anyone with an account can open the share.

### 4. Aria2

HTTPS certificates, 8 connections per server and no seeding after a torrent finishes are set on first boot. The rest needs the disk:

```sh
mkdir -p /mnt/usb/downloads /mnt/usb/.aria2
chown aria2:aria2 /mnt/usb/downloads /mnt/usb/.aria2
uci set aria2.main.dir='/mnt/usb/downloads'
uci set aria2.main.config_dir='/mnt/usb/.aria2'     # keeps the download list across reboots
uci set aria2.main.file_allocation='falloc'         # less fragmentation; ext4/f2fs/btrfs/xfs only, use 'none' on exFAT/FAT
uci set aria2.main.enabled='1'
uci commit aria2
/etc/init.d/aria2 restart
```

Then open **Services → AriaNG**. There is no login: aria2 is reachable from the LAN only.

**Removing a download:** pick *remove task and files*. A half-downloaded file left behind blocks downloading the same file again (aria2 error 10).

> [!WARNING]
> **Slow USB sticks:** 8 connections can download far faster than a cheap stick writes (one stick here wrote ~9 MB/s). The router then holds up to ~650 MB in RAM and aria2 waits for the disk: AriaNG shows *Connecting* for a minute or so, downloads continue. Routing is not affected. To avoid it, cap the speed near the disk's write speed (`uci set aria2.main.max_overall_download_limit='8M'`) or use a USB SSD.

### 5. TRIM (SSDs only)

Linux leaves TRIM off for USB disks. Many USB-SATA enclosures support it anyway; this keeps an SSD fast as it fills up. Find the enclosure's ID with `lsusb` (e.g. `174c:1153` for ASMedia ASM1153) and test it first:

```sh
echo unmap > /sys/block/sda/device/scsi_disk/*/provisioning_mode
fstrim -v /mnt/usb          # "... trimmed" = works; an I/O error = the enclosure cannot TRIM, stop here
```

The setting is lost on every reboot and replug. To keep it, set it whenever the disk appears and trim once a week (put your enclosure's ID in `BRIDGES`):

```sh
cat > /etc/hotplug.d/block/30-usb-trim <<'EOF'
#!/bin/sh
BRIDGES="174c:1153"
[ "$ACTION" = add ] && [ "$DEVTYPE" = disk ] || exit 0
case "$DEVNAME" in sd[a-z]*) ;; *) exit 0 ;; esac
d=$(readlink -f "/sys/block/$DEVNAME/device")
while [ -n "$d" ] && [ "$d" != / ]; do [ -f "$d/idVendor" ] && break; d=${d%/*}; done
[ -f "$d/idVendor" ] || exit 0
id="$(cat "$d/idVendor"):$(cat "$d/idProduct")"
case " $BRIDGES " in *" $id "*) ;; *) exit 0 ;; esac
log() { logger -t usb-trim "$DEVNAME ($id): $*"; }
# Max UNMAP size from the bridge (Block Limits VPD page, bytes 20-23); 0 = no UNMAP
hex=$(dd if="/sys/block/$DEVNAME/device/vpd_pgb0" bs=1 skip=20 count=4 2>/dev/null | hexdump -e '4/1 "%02x"')
blocks=0; [ ${#hex} -eq 8 ] && blocks=$((0x$hex))
[ "$blocks" -gt 0 ] || { log "bridge reports no UNMAP support, TRIM left off"; exit 0; }
for f in /sys/block/"$DEVNAME"/device/scsi_disk/*/provisioning_mode; do
    [ "$(cat "$f")" = unmap ] && continue
    echo unmap > "$f" 2>/dev/null
    [ "$(cat "$f")" = unmap ] && log "TRIM on" || { echo full > "$f"; log "could not turn TRIM on"; exit 0; }
done
q=/sys/block/$DEVNAME/queue
[ "$blocks" -lt 4294967295 ] && echo $((blocks * $(cat "$q/logical_block_size"))) > "$q/discard_max_bytes"
EOF
echo /etc/hotplug.d/block/30-usb-trim >> /etc/sysupgrade.conf    # keep it on sysupgrade
echo '30 4 * * 0 fstrim /mnt/usb' >> /etc/crontabs/root          # Sundays 04:30
/etc/init.d/cron restart
```

Check after a reboot with `lsblk --discard /dev/sda`: **DISC-MAX** shows the bridge's limit (`2G` on the ASM1153); `0B` means TRIM is off. The script only turns TRIM on when the bridge reports UNMAP support, so a wrong ID in `BRIDGES` leaves the disk as it was. `logread | grep usb-trim` shows what it did, but only for disks plugged in after boot: at boot the disk appears before the system log starts.

## Build your own

Fork the repo, enable Actions and edit:

| File | Contains |
|---|---|
| [`uci-defaults.sh`](uci-defaults.sh) | Router settings: VLAN, LAN IP, DHCP and hostname at the top, SQM speeds in section 3 |
| [`apk-list.txt`](apk-list.txt) | Packages to add |
| [`build.env`](build.env) | OpenWrt version, root partition size, packages to remove |

- Pushing a change to these files to `main` builds and publishes a release. Put `[skip ci]` in the commit message to prevent that.
- New stable OpenWrt versions are built automatically.
- Running the workflow by hand on any other branch gives a test image without a release.
- The `snapshot-25.12` branch builds the [snapshot pre-release](https://github.com/ulp1an/openwrt-cm5-router/releases/tag/v25.12-SNAPSHOT), which is not meant for daily use.

## Troubleshooting

| Problem | Solution |
|---|---|
| No WAN | `logread \| grep -i ppp`. `Timeout waiting for PADO packets` usually means a wrong VLAN. |
| No `eth1` | `dmesg \| grep -i r8169` |
| High latency under load | Lower the SQM speeds |
| CPU maxed out at 1 Gbps | Turn on software flow offloading under **Network → Firewall** |
| Setup went wrong | `cat /tmp/setup.log` (lost on reboot) |
| SSH: *REMOTE HOST IDENTIFICATION HAS CHANGED* after a clean install | `ssh-keygen -R 10.10.16.1` on the PC |
| AriaNG stuck on *Connecting* | aria2 is waiting for a slow disk (see the Aria2 warning), or not running: `logread \| grep aria2` |
| aria2: *Download aborted*, error 10 | A leftover partial file with the same name: delete it and its `.aria2` file |
| USB disk not mounted | `block info`, `logread \| grep -i -E 'block\|mount'` |

## Disclaimer

This is a personal project, shared as is. **There is no warranty of any kind and no promise of support or updates.** You use the scripts and images at your own risk: to the extent permitted by law, the author is not liable for any damage, including data loss, network outages, security incidents or broken hardware.

- **Data:** writing an image erases the SD card, and the USB steps erase the disk. Check the device name and make backups first.
- **Settings:** the defaults fit one specific connection (PPPoE, VLAN 35, 1000/50). Check them against your own ISP's.
- **Security:** a new install has no root password until you run `passwd`, and AriaNG has no login. Keeping the router updated and secure is up to you.
- **Unofficial:** not affiliated with or endorsed by the OpenWrt project, Raspberry Pi or Waveshare. Please report problems with these images here, not to them.

The warranty disclaimers in the [MIT license](LICENSE) and in the licenses of the software in the images apply as well.

## License

The files in this repository (scripts, workflow, documentation) are under the [MIT license](LICENSE), except `openwrt-signing-key.asc`, which is OpenWrt's public key.

**The images are not MIT.** They contain OpenWrt (GPL-2.0), the Linux kernel (GPL-2.0) and many other packages, each under its own license:

- **Source code:** every release names the OpenWrt revision it was built from and includes OpenWrt's `*.buildinfo` files, with the exact revision of every package feed and the build configuration. The code is at [github.com/openwrt/openwrt](https://github.com/openwrt/openwrt), the upstream archives at [sources.openwrt.org](https://sources.openwrt.org).
- **Package list:** the `*.manifest` file of each release.
- **Raspberry Pi boot firmware:** proprietary, for use on Raspberry Pi devices only. Its license is `LICENCE.broadcom` on the boot partition.
