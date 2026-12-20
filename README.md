# OpenWrt for Raspberry Pi CM5

[![Build](https://img.shields.io/github/actions/workflow/status/ulp1an/openwrt-cm5-router/build.yml?branch=main&label=build)](https://github.com/ulp1an/openwrt-cm5-router/actions/workflows/build.yml)
[![Stable release](https://img.shields.io/github/v/release/ulp1an/openwrt-cm5-router?label=stable)](https://github.com/ulp1an/openwrt-cm5-router/releases/latest)
[![Snapshot](https://img.shields.io/github/v/release/ulp1an/openwrt-cm5-router?include_prereleases&filter=*SNAPSHOT*&display_name=release&label=snapshot&color=orange)](https://github.com/ulp1an/openwrt-cm5-router/releases/tag/v25.12-SNAPSHOT)
[![License](https://img.shields.io/github/license/ulp1an/openwrt-cm5-router)](LICENSE)

OpenWrt image for the **Raspberry Pi CM5** on the **Waveshare CM5 Dual Gigabit Ethernet Mini**, preconfigured as a router for 1000/50 Mbps PPPoE fiber.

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

## Upgrade

In LuCI, open **System → Backup / Flash firmware** and flash `*-squashfs-sysupgrade.img.gz` with **Keep settings** checked.

- **Reset to this repo's values:** LAN IP, DHCP pool, WAN VLAN and DNS, SQM, flow offloading, hostname, timezone, SSH interface. Change these in the repo, not in LuCI.
- **Kept:** passwords, PPPoE login, port forwards, firewall rules, static leases, WireGuard, shares.

## USB storage and shares

USB disks are not shared automatically.

1. Mount the disk under **System → Mount Points** (ext4 recommended).
2. Add a share under **Services → Network Shares**. Keep **Allow guests** off.
3. Add the users over SSH (LuCI cannot manage them):

   | | |
   |---|---|
   | Add | `ksmbd.adduser -a <name>` |
   | Change password | `ksmbd.adduser -u <name>` |
   | Delete | `ksmbd.adduser -d <name>` |

   Then run `/etc/init.d/ksmbd restart`. Users are kept on sysupgrade, not on a clean install.

> [!NOTE]
> With **Force Root** on, every user can delete the files aria2 downloads, but **Allowed users** is ignored: anyone with an account can open the share.

### Aria2

HTTPS certificates, 8 connections per server and a random RPC token are set on first boot. The rest needs the disk:

1. Create the download folder and give it to the `aria2` user (over SSH):

   ```sh
   mkdir -p /mnt/usb/downloads /mnt/usb/.aria2
   chown aria2:aria2 /mnt/usb/downloads /mnt/usb/.aria2
   ```

2. In **Services → Aria2**: tick **Enabled**, set **Download directory** to `/mnt/usb/downloads` and **Config file directory** to `/mnt/usb/.aria2` (otherwise the download list is lost on reboot).
3. Open AriaNG and enter the RPC token (**AriaNg Settings → RPC → Secret Token**). Show it with `uci get aria2.main.rpc_secret`.

`/mnt/usb` is an example: use the mount point you chose.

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

## License

[MIT](LICENSE)
