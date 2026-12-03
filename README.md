# openwrt-cm5-router: OpenWrt for Raspberry Pi CM5 + Waveshare Dual Ethernet Mini

[![Build firmware](https://github.com/ulp1an/openwrt-cm5-router/actions/workflows/build.yml/badge.svg)](https://github.com/ulp1an/openwrt-cm5-router/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/ulp1an/openwrt-cm5-router?label=stable)](https://github.com/ulp1an/openwrt-cm5-router/releases/latest)
[![Snapshot](https://img.shields.io/github/v/release/ulp1an/openwrt-cm5-router?include_prereleases&filter=*SNAPSHOT*&display_name=release&label=snapshot&color=orange)](https://github.com/ulp1an/openwrt-cm5-router/releases/tag/v25.12-SNAPSHOT)

Ready-to-flash OpenWrt 25.12 images and a first-boot setup script that turn a **Raspberry Pi Compute Module 5** on the **Waveshare CM5 Dual Gigabit Ethernet Mini** board into a low-latency router for **1 Gbps PPPoE fiber**, with some NAS and download extras.

Everything lives in this repository: the package list, the setup script and the build settings. GitHub Actions builds a new image whenever they change or a new stable OpenWrt release comes out.

---

## What you get

**Router**
* `eth0` (the CM5's own port) → **LAN** on bridge `br-lan`, `10.10.16.1/24`
* `eth1` (the board's Realtek PCIe port) → **WAN**, **PPPoE** on VLAN 35 (configurable)
* **Cake SQM** on `pppoe-wan`, shaped to 950/50 Mbps for a 1000/50 Mbps plan, per-host fairness
* Fixed upstream DNS (`8.8.8.8`, `1.1.1.1`) instead of the ISP's
* **WireGuard** support, SSH on LAN only, IPv6 off
* Manual **RPS + IRQ pinning** over the 4 cores, applied through OpenWrt's packet steering service (re-applied after every interface event and network/firewall reload)
* Both ports shown in LuCI's port status

**NAS & extras**
* USB 3.0 storage (UAS) with ext4, exFAT, F2FS, NTFS3 and vfat
* **KSMBD** file sharing, **MiniDLNA** media server. A USB disk that gets mounted is shared on the LAN automatically, **read-only and without a password**; remove `ksmbd-hotplug` from `apk-list.txt` if you don't want that
* **Aria2** downloader with the AriaNG web UI
* **ttyd** web shell, `htop`, `ethtool`, `nano`, `lsblk` and friends

**Image**
* Built with the official OpenWrt Image Builder, unmodified packages
* **2 GiB** root partition (stock: 104 MiB)
* Left out: IPv6 daemons, WiFi (CM5 Lite has none), USB Ethernet and sound drivers

---

## Hardware

| | |
|---|---|
| Module | Raspberry Pi CM5, any RAM size, with or without eMMC/WiFi (used on a CM5 Lite booting from SD) |
| Board | Waveshare CM5 Dual Gigabit Ethernet Mini |
| Upstream | ONT connected straight to `eth1` (PPPoE over VLAN 35) |
| Storage | microSD card; USB disk for data |

The second port needs the `r8169` driver, which the images include. If `ls /sys/class/net` shows no `eth1`, check `dmesg | grep -i r8169`.

**Raspberry Pi 5:** same SoC (BCM2712) and the same OpenWrt `rpi-5` profile, so the setup works there too, but the Pi 5 has a single Ethernet port and the script expects the WAN on `eth1`. Add a second port and build your own image (see [Customizing](#customizing)): a PCIe NIC with the `r8169` driver works as is; for a USB adapter, take its driver (e.g. `kmod-usb-net-rtl8152`) out of `REMOVE_PACKAGES` in `build.env`.

---

## Quick start

1. **Download** `openwrt-<version>-bcm27xx-bcm2712-rpi-5-squashfs-factory.img.gz` from the [latest release](https://github.com/ulp1an/openwrt-cm5-router/releases/latest).
2. **Write it to the SD card** with USBImager, Raspberry Pi Imager or balenaEtcher. They all take the `.img.gz` as is.
3. **Connect** your PC to `eth0` and the ONT to `eth1`, then power on. The first boot runs the setup script once.
4. **Open LuCI** at <http://10.10.16.1> (your PC gets a `10.10.16.x` address over DHCP) and finish the setup:

   ```bash
   passwd    # root password: LuCI, SSH and the ttyd shell depend on it

   # PPPoE credentials (or LuCI: Network → Interfaces → wan → Edit)
   uci set network.wan.username='YOUR_PPPOE_USERNAME'
   uci set network.wan.password='YOUR_PPPOE_PASSWORD'
   uci commit network
   ifup wan
   ```

   The credentials are not in the script on purpose: the script is public, and in the Firmware Selector it is uploaded to a public build server. Until they are set, the WAN stays down.

5. **Check** that everything is up:

   ```bash
   ifstatus wan | grep '"up"'               # true
   tc -s qdisc show dev pppoe-wan | head -n 3  # cake is shaping
   cat /tmp/setup.log                       # notes/warnings from the setup script
   ```

   Then run a bufferbloat test (for example Waveform's). Under load, latency should barely move.

**Another ISP?** If your ISP uses a different VLAN, or an ISP modem in bridge mode does the tagging, change `WAN_VLAN` in `uci-defaults.sh` and build your own image (see [Customizing](#customizing)). The SQM overhead follows automatically.

---

## Upgrading

Flash the matching `*-squashfs-sysupgrade.img.gz` from the releases in LuCI under **System → Backup / Flash firmware**, with **Keep settings** checked.

**The repository is the source of truth.** After every upgrade the setup script runs again and resets the settings it manages to the values in the repo. Change those in the repo (and get a new build), not in LuCI:

| Reset to the repo's values on every upgrade | Kept as you set them |
|---|---|
| LAN IP, DHCP pool and lease time | PPPoE username/password, root password |
| WAN VLAN, WAN DNS servers | Port forwards, firewall rules, static DHCP leases |
| All SQM settings | WireGuard, KSMBD shares, Aria2, MiniDLNA |
| Hostname, timezone, SSH interface, flow offloading | Anything else the script doesn't touch |

**Don't use Attended Sysupgrade** (LuCI's *Attended Sysupgrade* page) on these images: it rebuilds the image on OpenWrt's server with the stock 104 MiB root partition and without this repo's build settings.

**Moving to a new SD card, or a clean flash?** Take a backup first (**System → Backup → Generate archive**). After writing the factory image, copy the backup onto the card's FAT boot partition as **`sysupgrade.tgz`** (Windows shows it as a drive). OpenWrt restores it on the first boot, so the PPPoE credentials and root password come back.

---

## Customizing

Fork the repository, enable Actions in the fork (**Actions** tab), change what you need, and the **Build firmware** workflow publishes the image in your fork's Releases.

**Build settings:** [`build.env`](build.env)

| Setting | Default | |
|---|---|---|
| `OPENWRT_VERSION` | `latest` | `latest` = current stable release, or a fixed version like `25.12.6` |
| `TARGET` / `PROFILE` | `bcm27xx/bcm2712` / `rpi-5` | The CM5 uses the Raspberry Pi 5 profile |
| `DEVICE` | `raspberrypi,5-compute-module` | Board name every image is checked for before it is published |
| `ROOTFS_PARTSIZE` | `2048` | Root partition in MiB |
| `REMOVE_PACKAGES` | IPv6, WiFi, USB Ethernet, sound | Default profile packages to leave out |

**Packages:** [`apk-list.txt`](apk-list.txt) is added on top of the profile's defaults.

**Router settings:** [`uci-defaults.sh`](uci-defaults.sh)

* SETTINGS block at the top: `WAN_VLAN` (ISP VLAN for PPPoE, default `35`, `''` = untagged), `LAN_IP` / `LAN_NETMASK`, DHCP pool (`DHCP_START`, `DHCP_LIMIT`, `DHCP_LEASETIME`) and `ROUTER_HOSTNAME`
* Section 3: SQM speeds (`download` / `upload` in kbit/s) · Section 6: timezone

**When builds run:**
* On every push to `main` (or a `snapshot-*` branch) that changes `uci-defaults.sh`, `apk-list.txt`, `build.env` or the workflow. To merge a change that shouldn't trigger a build, put `[skip ci]` in the commit message.
* Every day at 04:00 UTC, but only if a new stable OpenWrt release has no build yet.
* Every day at 04:00 UTC for each `snapshot-*` branch, but only if OpenWrt published a new snapshot revision since the current snapshot pre-release.
* By hand: **Actions → Build firmware → Run workflow**, where you can also override the version and root size.

**Test builds:** run the workflow by hand on any other branch. The images are attached to the workflow run for 7 days and no release is published.

Before anything is published, the workflow checks the setup script with ShellCheck, and the images for damage, CM5 support and the packages the router can't do without. Whether an image boots is only known once it runs on the hardware.

Releases are tagged `v<openwrt-version>-<n>`, with `n` counting builds of that OpenWrt version. Each release has the factory and sysupgrade images (squashfs and ext4), the package manifest and `sha256sums`. On the router, `/etc/custom-build-info` shows which commit an image was built from.

**Snapshot builds:** the `snapshot-25.12` branch builds from the OpenWrt `25.12-SNAPSHOT` Image Builder (the 25.12 branch between point releases: newer kernel and fixes). It builds on every push to that branch, daily when OpenWrt publishes a new snapshot revision (checked at 04:00 UTC), and by hand on that branch. They go to **one rolling pre-release**, [**`v25.12-SNAPSHOT`**](https://github.com/ulp1an/openwrt-cm5-router/releases/tag/v25.12-SNAPSHOT), titled `OpenWrt 25.12-SNAPSHOT r<revision>`: every snapshot build replaces it, so the release list always shows a single snapshot entry, which never becomes "Latest". Older snapshots are not kept. The snapshot package feeds move daily, so installing extra `kmod-*` packages on a snapshot image may fail after a while; for daily use stay on the regular releases. To start the branch for another series, set `OPENWRT_VERSION="<x.y>-SNAPSHOT"` in `build.env` on a `snapshot-<x.y>` branch.

GitHub pauses scheduled workflows after 60 days without any commit in the repository; it emails you first, and one click under **Actions** turns them back on.

---

## Other ways to install

<details>
<summary><b>OpenWrt Firmware Selector</b> (no GitHub, 104 MiB root partition)</summary>

1. Open [firmware-selector.openwrt.org](https://firmware-selector.openwrt.org/), pick the release and **Raspberry Pi 5** (`bcm27xx/bcm2712`, profile `rpi-5`).
2. Click **Customize installed packages and/or first boot script**.
3. In the package box, **keep the default list** and append the contents of `apk-list.txt` (pasting only `apk-list.txt` would drop base packages). Then delete these from the default list (delete them; don't add `-` entries):
   * `odhcpd-ipv6only odhcp6c`: IPv6 is off
   * `cypress-firmware-43455-sdio brcmfmac-nvram-43455-sdio kmod-brcmfmac wpad-basic-mbedtls`: only on a CM5 without WiFi
   * `kmod-usb-net-lan78xx kmod-usb-net-rtl8152`: only if you don't use USB Ethernet adapters
   * `kmod-sound-arm-bcm2835 kmod-sound-core`: no audio on a router

   Keep `ppp ppp-mod-pppoe`: the WAN is PPPoE.
4. Check the SETTINGS block at the top of `uci-defaults.sh`, then paste the whole script into **Script to run on first boot (uci-defaults)**.
5. **Request build** and flash the factory image.

The script is uploaded to OpenWrt's public build server and may be cached there: **never put secrets into it**. The Firmware Selector has no root partition size option (its build server allows up to 1024 MiB only through its API).
</details>

<details>
<summary><b>Image Builder on your own machine</b></summary>

```bash
mkdir -p files/etc/uci-defaults
cp uci-defaults.sh files/etc/uci-defaults/99-custom-setup
source build.env
make image PROFILE=rpi-5 FILES=files ROOTFS_PARTSIZE="$ROOTFS_PARTSIZE" \
    PACKAGES="$(cat apk-list.txt) $(for p in $REMOVE_PACKAGES; do printf -- '-%s ' "$p"; done)"
```

Run it inside the extracted `openwrt-imagebuilder-<version>-bcm27xx-bcm2712.Linux-x86_64` directory, after copying `uci-defaults.sh`, `apk-list.txt` and `build.env` into it. The workflow does the same, plus signature and checksum verification of the Image Builder download.
</details>

<details>
<summary><b>An already running OpenWrt</b></summary>

Download the files, **read them**, then run. Avoid piping a remote script straight into `sh`.

```bash
BASE=https://raw.githubusercontent.com/ulp1an/openwrt-cm5-router/main

apk update
wget -O /tmp/apk-list.txt "$BASE/apk-list.txt"
apk add $(cat /tmp/apk-list.txt)

wget -O /tmp/setup.sh "$BASE/uci-defaults.sh"
less /tmp/setup.sh
sh /tmp/setup.sh
```

The connection drops when the LAN IP changes; reconnect to `10.10.16.1`. Take a backup first: `sysupgrade -b /tmp/backup.tar.gz`.
</details>

---

## Configuration reference

| | |
|---|---|
| LAN | `10.10.16.1/24`, bridge `br-lan` with port `eth0` |
| DHCP | `10.10.16.100` – `10.10.16.120`, lease 1 h |
| WAN | PPPoE on `eth1.35` (`eth1.<WAN_VLAN>`, plain `eth1` if empty), device `pppoe-wan`, MSS clamping on, IPv6 off |
| DNS | dnsmasq forwards to `8.8.8.8` / `1.1.1.1` (set on WAN, ISP DNS ignored); leftover https-dns-proxy settings from older builds are cleaned up |
| SQM | cake (`piece_of_cake`) on `pppoe-wan`: 950 Mbps down / 50 Mbps up |
| SQM framing | linklayer ethernet, overhead 50 (38 Ethernet + 8 PPPoE + 4 VLAN; 46 without VLAN), MPU 84 |
| SQM options | download `nat wash dual-dsthost ingress`, upload `nat wash dual-srchost ack-filter` |
| CPU | OpenWrt's generic packet steering replaced by a platform hook: RPS on all cores (mask `f`, `rps_flow_cnt` 4096), WAN IRQs → CPU1, LAN IRQs → CPU2; `irqbalance` disabled if present |
| Kernel | `net.core.rps_sock_flow_entries=32768`, `net.core.netdev_max_backlog=5000` |
| Offloading | flow offloading off (software and hardware) |
| System | hostname `CM5-OpenWrt`, timezone Europe/Istanbul |
| SSH | Dropbear on LAN only |
| Upgrade checks | Attended Sysupgrade background checks off |

### Files

| File | On the router | Purpose |
|---|---|---|
| `uci-defaults.sh` | `/etc/uci-defaults/99-custom-setup` (runs on the first boot after an install or upgrade, then deleted) | The whole setup: network, SQM, DHCP, DNS, IPv6, SSH, time, `board.json`, and the two files below |
| (written by the script) | `/usr/libexec/platform/packet-steering.sh` | RPS and IRQ pinning; run by `/etc/init.d/packet_steering` in place of OpenWrt's generic steering |
| (written by the script) | `/etc/sysctl.d/90-net-tuning.conf` | Kernel network limits |
| `apk-list.txt` | | Packages added to the image |
| `build.env` | | Image build settings |
| `.github/workflows/build.yml` | | The build workflow |
| `openwrt-signing-key.asc` | | OpenWrt's public release key (from [openwrt/keyring](https://github.com/openwrt/keyring)), checks the Image Builder download |
| `sqm.conf` | | Reference copy of the SQM config the script applies |

---

## Troubleshooting

* **Setup log:** `/tmp/setup.log` (lost on reboot). It only holds notes and warnings, so a short log is normal.
* **WAN down:** PPPoE credentials set? `logread | grep -i ppp`. With a wrong VLAN, pppd logs `Timeout waiting for PADO packets`.
* **RPS mask `0`:** OpenWrt's `packet_steering` service writes `rps_cpus=0` about a second after every interface event unless `/usr/libexec/platform/packet-steering.sh` exists. Check that the file is there and executable, then `/etc/init.d/packet_steering restart`.
* **Latency under load still high:** lower the SQM `download`/`upload` rates before touching the overhead.
* **CPU is the bottleneck at 1 Gbit:** software flow offloading works with SQM (cake runs outside the netfilter flowtable). Try `uci set firewall.@defaults[0].flow_offloading='1'; uci commit firewall; fw4 reload` and compare with a bufferbloat test; to keep it, change it in the script too, or the next upgrade turns it off again.
* **Tuning check:** `grep eth /proc/interrupts` (eth1 counts on CPU1, eth0 on CPU2), `cat /sys/class/net/eth*/queues/rx-0/rps_cpus` (`f`), `logread -e network-tuning`.
* **Lighter image:** `ksmbd-avahi-service` pulls in avahi and dbus; drop it from `apk-list.txt` if you don't need SMB discovery on macOS/Linux.

---

## Disclaimer

Use at your own risk. The script overwrites parts of the network, firewall, SQM and system configuration; on a running system, back up first. The authors are not responsible for bricked devices, data loss or downtime.

## License

MIT, see [`LICENSE`](LICENSE).
