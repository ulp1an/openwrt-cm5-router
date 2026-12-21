#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 ulpian
#
# openwrt-cm5-router: first-boot setup for Raspberry Pi CM5 +
# Waveshare CM5-DUAL-ETH-MINI (OpenWrt 25.12)
# https://github.com/ulp1an/openwrt-cm5-router
#
# Runs in three situations:
#   - First boot:      installed as /etc/uci-defaults/99-custom-setup (the GitHub build
#                      does this) or pasted into the Firmware Selector's uci-defaults box.
#                      Runs before netifd starts, so no services are restarted.
#   - After sysupgrade with "Keep settings": runs again on the kept config, so the
#                      values set here replace changes made to them in LuCI.
#   - Live system:     run by hand; section 10 applies the changes at the end.
# Safe to run again: lists are emptied before being refilled, so nothing is added twice.
# Output goes to /tmp/setup.log (lost on reboot).

# ---- SETTINGS: edit before use -------------------------------------------------------
# VLAN id the ISP expects on the PPPoE link when the CM5 is connected straight to the ONT.
# Set it to '' if an ISP modem in bridge mode does the tagging.
WAN_VLAN='35'
# LAN address and netmask of the router
LAN_IP='10.10.16.1'
LAN_NETMASK='255.255.255.0'
# DHCP pool: host numbers DHCP_START .. DHCP_START+DHCP_LIMIT-1 of the LAN (100-120 here)
DHCP_START='100'
DHCP_LIMIT='21'
DHCP_LEASETIME='1h'
ROUTER_HOSTNAME='CM5-OpenWrt'
# PPPoE username/password are deliberately NOT set here: this script is public (GitHub)
# and may go to the Firmware Selector's build server. Enter them after flashing (README).
# ---------------------------------------------------------------------------------------

echo "CM5 setup running, log: /tmp/setup.log" >&2
exec >/tmp/setup.log 2>&1

# Returns the id of the `config device` with the given name, creating it if missing.
dev_section() {
    local name="$1" sec
    sec=$(uci -q -X show network | sed -n "s/^network\.\([^.]*\)\.name='$name'$/\1/p" | head -n1)
    if [ -z "$sec" ]; then
        sec=$(uci add network device)
        uci set network."$sec".name="$name"
    fi
    echo "$sec"
}

# 0. TUNING FILES (RPS, IRQ pinning, kernel limits)
# Written by this script so it stays a single file: the OpenWrt Firmware Selector only
# accepts one uci-defaults script, no extra files. Quoted heredocs: nothing expands.
#
# RPS + IRQ pinning go into OpenWrt's platform hook for packet steering:
# /etc/init.d/packet_steering re-runs steering 1 s after every interface event and
# whenever the network or firewall config is applied, and OpenWrt's own steering script
# would rewrite the RPS masks each time, undoing tuning applied anywhere else. When
# /usr/libexec/platform/packet-steering.sh exists the service runs it instead, so the
# tuning is re-applied on every one of those runs.
mkdir -p /usr/libexec/platform
cat > /usr/libexec/platform/packet-steering.sh <<'STEERING_EOF'
#!/bin/sh
#
# Written by the openwrt-cm5-router setup (uci-defaults).
#
# RPS + IRQ pinning for the CM5 dual-ethernet setup. Run by /etc/init.d/packet_steering
# (at boot, after interface events and when the network or firewall config is applied)
# in place of OpenWrt's generic packet-steering.uc. Its argument
# (network.globals.packet_steering) is ignored. Every value is checked first, so
# repeated runs only log real changes.

log() { logger -t network-tuning "$*"; }

# device:cpu  ->  WAN (eth1) IRQs on CPU1, LAN (eth0) IRQs on CPU2
for pair in eth1:1 eth0:2; do
    dev=${pair%%:*}
    cpu=${pair##*:}
    q=/sys/class/net/$dev/queues
    [ -d "$q/rx-0" ] || continue

    # RPS: spread receive processing over all 4 cores (every rx queue), with a 4096-entry
    # RFS flow table per queue. No XPS: each NIC has a single tx queue, and the kernel
    # rejects xps_cpus there (nothing to steer between).
    for rx in "$q"/rx-*; do
        [ "$(cat "$rx/rps_flow_cnt" 2>/dev/null)" = "4096" ] || echo 4096 > "$rx/rps_flow_cnt" 2>/dev/null
        [ "$(cat "$rx/rps_cpus" 2>/dev/null)" = "f" ] && continue
        if echo f > "$rx/rps_cpus" 2>/dev/null; then
            log "$dev: ${rx##*/} RPS mask set to f"
        else
            log "$dev: FAILED to set RPS mask on ${rx##*/}"
        fi
    done

    # IRQ pinning: match the IRQ name (last column) exactly, e.g. "eth1" or "eth1-rx-0"
    for irq in $(awk -v d="$dev" '$NF ~ ("^" d "([-_].*)?$") { sub(":", "", $1); print $1 }' /proc/interrupts); do
        case "$irq" in ''|*[!0-9]*) continue ;; esac
        [ "$(cat "/proc/irq/$irq/smp_affinity_list" 2>/dev/null)" = "$cpu" ] && continue
        if echo "$cpu" > "/proc/irq/$irq/smp_affinity_list" 2>/dev/null; then
            log "$dev: IRQ $irq pinned to CPU$cpu"
        else
            log "$dev: FAILED to pin IRQ $irq to CPU$cpu"
        fi
    done
done

exit 0
STEERING_EOF
chmod 0755 /usr/libexec/platform/packet-steering.sh

cat > /etc/sysctl.d/90-net-tuning.conf <<'SYSCTL_EOF'
# Written by the openwrt-cm5-router setup (uci-defaults), applied at every boot.
# Global RFS table (packet-steering.sh sets 4096 per rx queue): packets for programs on
# the router (aria2, ksmbd) go to the CPU they run on; forwarded traffic uses plain RPS.
net.core.rps_sock_flow_entries=32768
# Per-CPU queue that RPS hands packets to (default 1000): room for bursts at 1 Gbit
net.core.netdev_max_backlog=5000
SYSCTL_EOF

# 1. NETWORK CONFIGURATION (LAN=eth0 via br-lan, WAN=eth1)
# LAN stays on the stock bridge (br-lan) so WiFi or extra ports can be added later.
# Most of these values match OpenWrt's default config; setting them anyway keeps the
# result the same if those defaults ever change.
BR_SEC=$(dev_section br-lan)
uci set network."$BR_SEC".type='bridge'
uci -q delete network."$BR_SEC".ports
uci add_list network."$BR_SEC".ports='eth0'

uci set network.lan=interface
uci set network.lan.device='br-lan'
uci set network.lan.proto='static'
uci set network.lan.ipaddr="$LAN_IP"
uci set network.lan.netmask="$LAN_NETMASK"

# WAN: PPPoE on eth1 (or eth1.<VLAN>); the PPP link shows up as device 'pppoe-wan'.
# An existing username/password (sysupgrade, live run) is left untouched.
WAN_DEV=eth1
[ -n "$WAN_VLAN" ] && WAN_DEV="eth1.$WAN_VLAN"
uci set network.wan=interface
uci set network.wan.proto='pppoe'
uci set network.wan.device="$WAN_DEV"
uci set network.wan.ipv6='0'                # no IPv6 on the PPP link (see section 5)
if [ -z "$(uci -q get network.wan.username)" ]; then
    echo "NOTE: PPPoE username/password not set yet; WAN stays down until they are (see README)"
fi

# Fixed upstream resolvers instead of the ISP's: dnsmasq forwards LAN queries to these.
uci set network.wan.peerdns='0'
uci -q delete network.wan.dns
uci add_list network.wan.dns='8.8.8.8'
uci add_list network.wan.dns='1.1.1.1'

# Board description (/etc/board.json): OpenWrt's board definition for the CM5 only knows
# eth0 (LAN), so LuCI's port status would not show eth1. Rebuilt with OpenWrt's own
# helpers: same as stock (model + lan) plus wan, and identical on every run. In normal
# operation only LuCI reads it; the network config itself is set above.
BOARD_TMP=/tmp/board.json.new
rm -f "$BOARD_TMP"                          # the helpers would load a leftover file
(
    # shellcheck disable=SC2034  # read by the helpers sourced below
    CFG="$BOARD_TMP"
    . /lib/functions/uci-defaults.sh
    board_config_update                  # empty file -> model id/name from /tmp/sysinfo
    ucidef_set_interface_lan 'eth0'
    ucidef_set_interface_wan 'eth1' 'pppoe'
    board_config_flush
) && [ -s "$BOARD_TMP" ] && mv "$BOARD_TMP" /etc/board.json || echo "WARNING: could not update /etc/board.json"

# 2. FIREWALL
# MSS clamping on the WAN zone: PPPoE lowers the MTU to 1492; without clamping, TCP
# connections to sites that break path MTU discovery stall. Stock default, set anyway.
WAN_ZONE=$(uci -q -X show firewall | sed -n "s/^firewall\.\([^.]*\)\.name='wan'$/\1/p" | head -n1)
[ -n "$WAN_ZONE" ] && uci set firewall."$WAN_ZONE".mtu_fix='1'

# 3. SQM (FTTH plan 1000/50 Mbps, shaped to 950/50)
# Upload measures ~55 Mbps (the ISP provisions a little above the plan), so 50 is ~90%
# of the real rate. If your upload measures only ~50 with SQM off, use ~45000 instead.
# Shaped on the PPP device 'pppoe-wan', not on eth1: on eth1 cake would see PPPoE frames
# and its 'nat' lookup (per-host fairness) would not work. Behind another router (WAN =
# DHCP on eth1) shape eth1 instead, with the same overhead: the bottleneck is still the
# PPPoE fiber link.
uci -q delete sqm.eth1      # disabled example section shipped by sqm-scripts
# Rebuilt from scratch: options added in LuCI do not survive a sysupgrade.
uci -q delete sqm.wan
uci set sqm.wan=queue
uci set sqm.wan.enabled='1'
uci set sqm.wan.interface='pppoe-wan'
uci set sqm.wan.download='950000'
uci set sqm.wan.upload='50000'
uci set sqm.wan.qdisc='cake'
uci set sqm.wan.script='piece_of_cake.qos'  # cake with a single tin: no DSCP priorities
# Overhead: on pppoe-wan cake sees bare IP packets, so all framing must be counted:
# 38 Ethernet (preamble+IFG+header+FCS) + 8 PPPoE = 46, +4 with a VLAN tag = 50.
# linklayer 'ethernet' makes sqm pass it to cake ('none', the default, drops it).
SQM_OVERHEAD=46
[ -n "$WAN_VLAN" ] && SQM_OVERHEAD=50
uci set sqm.wan.linklayer='ethernet'
uci set sqm.wan.overhead="$SQM_OVERHEAD"
# MPU 84: the smallest Ethernet frame on the wire (64 bytes + 20 preamble/IFG).
# The *_advanced flags are only read by LuCI: they keep the options after them visible
# there, and LuCI deletes options it hides when the SQM page is saved.
uci set sqm.wan.linklayer_advanced='1'
uci set sqm.wan.tcMPU='84'
# Advanced cake options:
#   nat           -> look up conntrack so fairness is per internal host, not per WAN IP
#   wash          -> clear DSCP marks (ECN bits stay), e.g. stray marks from the ISP
#   dual-*host    -> fair share per host first, then per flow
#   ack-filter    -> drop redundant ACKs on the narrow upload side (egress only)
#   ingress       -> (download side) count dropped packets against the shaper, the
#                    recommended cake mode when shaping on the IFB after the bottleneck
uci set sqm.wan.qdisc_advanced='1'
uci set sqm.wan.qdisc_really_really_advanced='1'
uci set sqm.wan.iqdisc_opts='nat wash dual-dsthost ingress'
uci set sqm.wan.eqdisc_opts='nat wash dual-srchost ack-filter'

# 4. DHCP (pool and lease time from SETTINGS)
uci set dhcp.lan.leasetime="$DHCP_LEASETIME"
uci set dhcp.lan.start="$DHCP_START"
uci set dhcp.lan.limit="$DHCP_LIMIT"

# 5. IPv6 OFF
# wan6 is only created when the board definition has a WAN port (the CM5's has none,
# today); ula_prefix and ip6assign are in OpenWrt's default network config.
uci -q delete network.wan6
uci -q delete network.globals.ula_prefix
uci -q delete network.lan.ip6assign
# ipv6 '0' on a device: no IPv6 on it at all, not even a link-local address.
uci set network."$BR_SEC".ipv6='0'
WAN_SEC=$(dev_section eth1)
uci set network."$WAN_SEC".ipv6='0'
# The VLAN device would still get one: declare it explicitly (the same 8021q section
# LuCI writes) so the option can be set on it too.
if [ -n "$WAN_VLAN" ]; then
    VLAN_SEC=$(dev_section "eth1.$WAN_VLAN")
    uci set network."$VLAN_SEC".type='8021q'
    uci set network."$VLAN_SEC".ifname='eth1'
    uci set network."$VLAN_SEC".vid="$WAN_VLAN"
    uci set network."$VLAN_SEC".ipv6='0'
fi
# The stock firewall config lists wan6 in the wan zone: drop it there too.
[ -n "$WAN_ZONE" ] && uci -q del_list firewall."$WAN_ZONE".network='wan6'

# 6. SYSTEM & TIME (UTC+3)
# timezone is what the system uses; zonename only names it in LuCI (no zoneinfo files).
uci set system.@system[0].hostname="$ROUTER_HOSTNAME"
uci set system.@system[0].zonename='Europe/Istanbul'
uci set system.@system[0].timezone='<+03>-3'

# 7. SECURITY: SSH ONLY ON LAN
# The option is 'Interface' (capital I): dropbear listens only on the lan address and
# re-binds on every lan ifup (a second layer: the firewall blocks WAN anyway).
if uci -q get dropbear.@dropbear[0] >/dev/null; then
    uci set dropbear.@dropbear[0].Interface='lan'
fi

# 8. ARIA2
# aria2 runs in a procd jail that only sees the files named in its config: without the
# CA bundle every HTTPS download fails ("unable to get local issuer certificate").
# 8 connections per server, file split into 8 parts (default 1 / 5): a single HTTP
# connection to a mirror often tops out far below 1 Gbit.
# Torrents stop seeding as soon as the download finishes: seed_time 0 ends seeding,
# seed_ratio 0.0 means the share ratio plays no part.
# The download folder and the rest need the USB disk: see README, "Aria2".
if uci -q get aria2.main >/dev/null; then
    uci set aria2.main.ca_certificate='/etc/ssl/certs/ca-certificates.crt'
    uci set aria2.main.max_connection_per_server='8'
    uci set aria2.main.split='8'
    uci set aria2.main.seed_time='0'
    uci set aria2.main.seed_ratio='0.0'
fi

# 9. COMMIT
# On first boot (and after a sysupgrade) OpenWrt commits once all uci-defaults scripts
# have run; this loop is for the live run. Configs of missing packages are skipped.
for cfg in network dhcp firewall system sqm dropbear aria2; do
    [ -f /etc/config/$cfg ] && uci commit $cfg
done

# 10. APPLY (live system only)
# During first boot uci-defaults runs before netifd; services start normally afterwards.
if pidof netifd >/dev/null; then
    # Tuning files from section 0
    [ -x /etc/init.d/sysctl ] && /etc/init.d/sysctl restart
    [ -x /etc/init.d/packet_steering ] && /etc/init.d/packet_steering restart
    /etc/init.d/system reload          # hostname + timezone
    /etc/init.d/dropbear restart       # SSH on lan only (section 7)
    /etc/init.d/firewall reload
    # aria2 is not restarted: its new settings apply at its next start.
    # Last: this drops the current SSH session if the LAN IP changes. dnsmasq, dropbear
    # and sqm follow on their own when the interfaces come back up.
    /etc/init.d/network restart
fi

exit 0
