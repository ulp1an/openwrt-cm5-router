# OpenWrt for Raspberry Pi CM5

<p align="center">
  <img src="docs/banner.png" width="880" alt="OpenWrt for Raspberry Pi CM5 on the Waveshare CM5-DUAL-ETH-MINI. WAN is eth1, LAN is eth0.">
</p>

[![Build](https://img.shields.io/github/actions/workflow/status/ulp1an/openwrt-cm5-router/build.yml?branch=main&label=build)](https://github.com/ulp1an/openwrt-cm5-router/actions/workflows/build.yml)
[![Stable release](https://img.shields.io/github/v/release/ulp1an/openwrt-cm5-router?label=stable)](https://github.com/ulp1an/openwrt-cm5-router/releases/latest)
[![Snapshot](https://img.shields.io/github/v/release/ulp1an/openwrt-cm5-router?include_prereleases&filter=*SNAPSHOT*&display_name=release&label=snapshot&color=orange)](https://github.com/ulp1an/openwrt-cm5-router/releases/tag/v25.12-SNAPSHOT)
[![License](https://img.shields.io/github/license/ulp1an/openwrt-cm5-router)](LICENSE)

An OpenWrt image for the **Raspberry Pi CM5** on the **Waveshare CM5 Dual Gigabit Ethernet Mini**, set up out of the box as a router for 1000/50 Mbps PPPoE fiber.

## Highlights

1. **Gigabit SQM:** cake keeps your ping low, even when the line is maxed out.
2. **Tuned for the CM5:** IRQ pinning and RPS spread the network load across all four cores.
3. **Ready to go on first boot:** LAN, WAN, DNS, SQM, and SSH are already set up. Just set a password and enter your PPPoE login.
4. **Automatic builds:** the repo checks for a new OpenWrt release every day and builds a fresh image when one comes out.
5. **Extras built in:** WireGuard, KSMBD, MiniDLNA, and Aria2 are there when you need them.

**Bufferbloat grade: A+.** 936.6 Mbps down, 46.8 Mbps up, and +0 ms of added latency on a 1000/50 Mbps PPPoE line with SQM on. In a separate load test, no CPU core went above 57%. Your results will depend on your connection.

## Defaults

| Setting | Value |
|---|---|
| LAN | `eth0`, `10.10.16.1/24`, DHCP `.100`–`.120` |
| WAN | `eth1`, PPPoE on VLAN 35 |
| DNS | `8.8.8.8`, `1.1.1.1` |
| SQM | cake, 950/50 Mbps |
| SSH | LAN only |
| IPv6 | Off |
| Wi-Fi | Drivers not included |
| Root partition | 2 GiB |
| Included | WireGuard, KSMBD, MiniDLNA, Aria2 + AriaNG, web terminal |

MiniDLNA and Aria2 stay off until you turn them on in LuCI.

## Install

<p align="center">
  <img src="docs/wiring.png" width="880" alt="Wiring: the ONT goes to WAN (eth1); a PC, or a switch with the other devices, goes to LAN (eth0).">
</p>

1. Download `*-squashfs-factory.img.gz` from the [latest release](https://github.com/ulp1an/openwrt-cm5-router/releases/latest) and write it to your SD card.
2. Plug your PC into `eth0` and the ONT into `eth1`, then power it on.
3. Log in with `ssh root@10.10.16.1` (there's no password yet) and run:

   ```bash
   passwd
   uci set network.wan.username='PPPOE_USERNAME'
   uci set network.wan.password='PPPOE_PASSWORD'
   uci commit network
   ifup wan
   ```

4. Optional: to log in with a key instead of a password, run this on your PC. `ssh-copy-id` won't work here because Dropbear reads `/etc/dropbear/authorized_keys`, not `~/.ssh/authorized_keys`:

   ```bash
   ssh-keygen -t ed25519            # only if ~/.ssh/id_ed25519 does not exist yet
   cat ~/.ssh/id_ed25519.pub | ssh root@10.10.16.1 'cat >> /etc/dropbear/authorized_keys && chmod 600 /etc/dropbear/authorized_keys'
   ```

   Your key survives a sysupgrade, but not a clean install.

> [!TIP]
> After a clean install, the router has a new SSH host key, so `ssh` will refuse to connect and say *REMOTE HOST IDENTIFICATION HAS CHANGED*. That's expected. Run `ssh-keygen -R 10.10.16.1` on your PC and connect again.

## Upgrade

In LuCI, go to **System → Backup / Flash firmware** and flash `*-squashfs-sysupgrade.img.gz` with **Keep settings** checked.

- **Reset to this repo's values:** LAN IP, DHCP pool, WAN VLAN and DNS, SQM, hostname, time zone, SSH interface, and aria2's connections, seeding, and certificate. To change these for good, edit them in the repo, not in LuCI.
- **Kept:** passwords, PPPoE login, port forwards, firewall rules, static leases, WireGuard, and shares.

## USB storage and shares

USB disks aren't shared or mounted at a fixed path automatically. The steps below use `/mnt/usb`. Run them over SSH.

### 1. Prepare the disk

Find out which device your disk is (`sda` below) and check what's on it. **This erases everything on the disk.**

```sh
block info | grep sd
printf 'g\nn\n1\n\n\nw\n' | fdisk /dev/sda     # new GPT table with one partition (sda1)
mkfs.ext4 -L usbdata -m 0 /dev/sda1
```

You need the `fdisk` line if the disk has several partitions, like an old macOS or Windows disk. If it already has just one partition, `sda1`, you can skip it.

Go with ext4: aria2 runs as its own user and needs file permissions, and ext4 recovers well after a power outage. The downside is that Windows can't read the disk if you plug it in directly, so use the network share instead.

### 2. Mount it at a fixed path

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

The disk is mounted by UUID, so it always shows up at `/mnt/usb`, no matter which port it's in. You can do the same thing in LuCI under **System → Mount Points**.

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

You can also edit the share under **Services → Network Shares**. Users can only be managed over SSH:

| | |
|---|---|
| Add | `ksmbd.adduser -a <name>` |
| Change password | `ksmbd.adduser -u <name>` |
| Delete | `ksmbd.adduser -d <name>` |

Then run `/etc/init.d/ksmbd restart`. Open the share at `\\10.10.16.1\usb` (Windows) or `smb://10.10.16.1/usb` (Linux). Users survive a sysupgrade, but not a clean install.

> [!NOTE]
> With **Force Root** on, any user can delete files that aria2 downloaded. The catch is that **Allowed users** is ignored, so anyone with an account can open the share.

### 4. Aria2

First boot already sets up the HTTPS certificate, 8 connections per server, and no seeding once a torrent finishes. The rest needs your disk:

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

Then open **Services → AriaNG**. There's no login, since aria2 can only be reached from the LAN.

**Removing a download:** choose *remove task and files*. If you leave a half-finished file behind, you won't be able to download that file again (aria2 error 10).

> [!WARNING]
> **Slow USB sticks:** 8 connections can download much faster than a cheap stick can write (one we tried managed about 9 MB/s). When that happens, the router holds up to about 650 MB in RAM while aria2 waits for the disk. AriaNG may show *Connecting* for a minute or so, but your downloads keep going and routing isn't affected. To avoid it, cap the speed near what the disk can write (`uci set aria2.main.max_overall_download_limit='8M'`) or use a USB SSD.

### 5. TRIM (SSDs only)

Linux leaves TRIM off for USB disks, but many USB-to-SATA enclosures support it anyway. Turning it on helps your SSD stay fast as it fills up. Find your enclosure's ID with `lsusb` (for example, `174c:1153` for the ASMedia ASM1153) and test it first:

```sh
echo unmap > /sys/block/sda/device/scsi_disk/*/provisioning_mode
fstrim -v /mnt/usb          # "... trimmed" = works; an I/O error = the enclosure cannot TRIM, stop here
```

This setting is lost every time you reboot or replug the disk. To make it stick, the script below turns TRIM on whenever the disk shows up, and a cron job trims it once a week. Put your enclosure's ID in `BRIDGES`:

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

After a reboot, check it with `lsblk --discard /dev/sda`. **DISC-MAX** shows the bridge's limit (`2G` on the ASM1153), and `0B` means TRIM is off. The script only turns TRIM on if the bridge says it supports UNMAP, so a wrong ID in `BRIDGES` won't change anything on your disk. Run `logread | grep usb-trim` to see what it did. That only works for disks plugged in after boot, because at boot the disk shows up before the system log starts.

## Build your own

Fork the repo, enable Actions, and edit these files:

| File | What's in it |
|---|---|
| [`uci-defaults.sh`](uci-defaults.sh) | Router settings: VLAN, LAN IP, DHCP, and hostname at the top, SQM speeds in section 3 |
| [`apk-list.txt`](apk-list.txt) | Packages to add |
| [`build.env`](build.env) | OpenWrt version, root partition size, and packages to remove |

- Pushing a change to any of these files on `main` builds and publishes a release. To skip that, put `[skip ci]` in the commit message.
- New stable OpenWrt versions are built automatically.
- To get a test image without publishing a release, run the workflow by hand on any other branch.
- The `snapshot-25.12` branch builds the [snapshot pre-release](https://github.com/ulp1an/openwrt-cm5-router/releases/tag/v25.12-SNAPSHOT), which isn't meant for everyday use.

## Troubleshooting

| Problem | What to do |
|---|---|
| No WAN | Run `logread \| grep -i ppp`. `Timeout waiting for PADO packets` usually means the VLAN is wrong. |
| No `eth1` | Run `dmesg \| grep -i r8169` |
| High latency under load | Lower the SQM speeds |
| CPU maxed out at 1 Gbps | Turn on software flow offloading under **Network → Firewall** |
| Something went wrong during setup | Run `cat /tmp/setup.log` (it's gone after a reboot) |
| SSH says *REMOTE HOST IDENTIFICATION HAS CHANGED* after a clean install | Run `ssh-keygen -R 10.10.16.1` on your PC |
| AriaNG is stuck on *Connecting* | aria2 is either waiting on a slow disk (see the Aria2 warning) or not running: `logread \| grep aria2` |
| aria2 says *Download aborted*, error 10 | There's a leftover partial file with the same name. Delete it and its `.aria2` file. |
| USB disk isn't mounted | Run `block info` and `logread \| grep -i -E 'block\|mount'` |

## Disclaimer

This is a personal project, shared as is. **There is no warranty of any kind, and no promise of support or updates.** You use the scripts and images at your own risk. To the extent permitted by law, the author is not liable for any damage, including data loss, network outages, security incidents, or broken hardware.

- **Data:** writing an image erases the SD card, and the USB steps erase the disk. Double-check the device name and back up your files first.
- **Settings:** the defaults are for one specific connection (PPPoE, VLAN 35, 1000/50). Check them against what your ISP uses.
- **Security:** a new install has no root password until you run `passwd`, and AriaNG has no login. Keeping the router updated and secure is up to you.
- **Unofficial:** this project is not affiliated with or endorsed by the OpenWrt project, Raspberry Pi, or Waveshare. If you run into a problem with these images, please report it here, not to them.

The warranty disclaimers in the [MIT license](LICENSE) and in the licenses of the software in the images also apply.

## License

The files in this repo (scripts, workflow, and documentation) are under the [MIT license](LICENSE), except for `openwrt-signing-key.asc`, which is OpenWrt's public key.

**The images are not MIT-licensed.** They contain OpenWrt (GPL-2.0), the Linux kernel (GPL-2.0), and many other packages, each under its own license:

- **Source code:** every release names the OpenWrt revision it was built from and includes OpenWrt's `*.buildinfo` files, which list the build configuration and the exact revision of every package feed. The code is at [github.com/openwrt/openwrt](https://github.com/openwrt/openwrt), and the upstream archives are at [sources.openwrt.org](https://sources.openwrt.org).
- **Package list:** see the `*.manifest` file in each release.
- **Raspberry Pi boot firmware:** proprietary, for use on Raspberry Pi devices only. Its license is in `LICENCE.broadcom` on the boot partition.
