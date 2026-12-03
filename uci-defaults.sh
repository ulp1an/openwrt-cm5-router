#!/bin/sh
#
# openwrt-cm5-router: first-boot setup for Raspberry Pi CM5 + Waveshare CM5-DUAL-ETH-MINI (OpenWrt 25.12)
# https://github.com/ulp1an/openwrt-cm5-router
#
# Works in two modes:
#   - First boot:    pasted into the Firmware Selector's uci-defaults box, or placed at
#                    /etc/uci-defaults/99-custom-setup with Image Builder. Runs once on
#                    first boot (before netifd starts, so no service restarts are done).
#   - Live system:   run by hand; services are reloaded at the end.

# ---- SETTINGS: edit before use -------------------------------------------------------
# VLAN id the ISP expects on the PPPoE link when the CM5 is connected straight to the ONT.
# Set it to '' if an ISP modem in bridge mode does the tagging.
WAN_VLAN='35'
# LAN address of the router (LAN is a /24 unless LAN_NETMASK says otherwise)
LAN_IP='10.10.16.1'
LAN_NETMASK='255.255.255.0'
# DHCP pool: host numbers DHCP_START .. DHCP_START+DHCP_LIMIT-1 of the LAN (100-120 here)
DHCP_START='100'
DHCP_LIMIT='21'
DHCP_LEASETIME='1h'
ROUTER_HOSTNAME='CM5-OpenWrt'
# PPPoE username/password are deliberately NOT set here: this script may be sent to a
# public build server (Firmware Selector). Enter them after flashing, see README.
# ---------------------------------------------------------------------------------------

echo "CM5 setup running, log: /tmp/setup.log" >&2
exec >/tmp/setup.log 2>&1

# Returns the section id of the `config device` with the given name, creating it if missing.
dev_section() {
    local name="$1" sec
    sec=$(uci -q -X show network | sed -n "s/^network\.\([^.]*\)\.name='$name'$/\1/p" | head -n1)
    if [ -z "$sec" ]; then
        sec=$(uci add network device)
        uci set network."$sec".name="$name"
    fi
    echo "$sec"
}

# 0. TUNING FILES
# Written by this script so it is self-contained: the OpenWrt Firmware Selector only
# accepts a single uci-defaults script, no extra files. Quoted heredocs: nothing expands.
#
# RPS + IRQ pinning go into OpenWrt's platform hook for packet steering. Since 24.10,
# /etc/init.d/packet_steering re-runs steering 1 s after every interface event and on
# every network/firewall reload; with packet_steering='0' its own script writes
# rps_cpus=0 everywhere, which silently undid any tuning applied from a hotplug script.
# When /usr/libexec/platform/packet-steering.sh exists the service runs it instead, so
# the tuning is re-applied by the very service that used to reset it.
mkdir -p /usr/libexec/platform /etc/sysctl.d
cat > /usr/libexec/platform/packet-steering.sh <<'STEERING_EOF'
#!/bin/sh
#
# Written by the openwrt-cm5-router setup (uci-defaults).
#
# RPS + IRQ pinning for the CM5 dual-ethernet setup. Run by /etc/init.d/packet_steering
# (at boot, after every interface event and on network/firewall reloads) in place of
# OpenWrt's generic packet-steering.uc. The argument (network.globals.packet_steering)
# is ignored. Every value is checked first, so repeated runs only log real changes.

log() { logger -t network-tuning "$*"; }

# device:cpu  ->  WAN (eth1) IRQs on CPU1, LAN (eth0) IRQs on CPU2
for pair in eth1:1 eth0:2; do
    dev=${pair%%:*}
    cpu=${pair##*:}
    q=/sys/class/net/$dev/queues
    [ -d "$q/rx-0" ] || continue

    # RPS: spread receive processing over all 4 cores (every rx queue). No XPS: both
    # NICs have a single tx queue, where the kernel offers no xps_cpus.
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
# Hotplug script used by earlier versions of this setup (its tuning was reset, see above)
rm -f /etc/hotplug.d/iface/99-net-tuning
[ -x /etc/init.d/packet_steering ] && /etc/init.d/packet_steering enable

cat > /etc/sysctl.d/90-net-tuning.conf <<'SYSCTL_EOF'
# Written by the openwrt-cm5-router setup (uci-defaults), applied at every boot.
# Global RFS table size (works with rps_flow_cnt=4096 per queue set by packet-steering.sh)
net.core.rps_sock_flow_entries=32768
# Larger input backlog for bursts at 1 Gbit
net.core.netdev_max_backlog=5000
SYSCTL_EOF

# 1. NETWORK CONFIGURATION (LAN=eth0 via br-lan, WAN=eth1)
# LAN stays on a bridge so WiFi or extra ports can be added later.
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
# Existing username/password (re-run on a live system) are left untouched.
WAN_DEV=eth1
[ -n "$WAN_VLAN" ] && WAN_DEV="eth1.$WAN_VLAN"
uci -q get network.wan >/dev/null || uci set network.wan=interface
uci set network.wan.proto='pppoe'
uci set network.wan.device="$WAN_DEV"
uci set network.wan.ipv6='0'
if [ -z "$(uci -q get network.wan.username)" ]; then
    echo "NOTE: PPPoE username/password not set yet; WAN stays down until they are (see README)"
fi

# Fixed upstream resolvers instead of the ISP's: dnsmasq forwards LAN queries to these.
uci set network.wan.peerdns='0'
uci -q delete network.wan.dns
uci add_list network.wan.dns='8.8.8.8'
uci add_list network.wan.dns='1.1.1.1'

# Board description (/etc/board.json): the stock rpi-5 profile only knows eth0 (LAN), so
# LuCI's port status would not show eth1. Rebuilt with OpenWrt's own helpers: same as
# stock (model + lan) plus wan, and identical on every run. Only LuCI reads it here;
# the network config itself is set above.
BOARD_TMP=/tmp/board.json.new
rm -f "$BOARD_TMP"
(
    # shellcheck disable=SC2034  # read by the helpers sourced below
    CFG="$BOARD_TMP"
    . /lib/functions/uci-defaults.sh
    board_config_update                  # empty file -> model id/name from /tmp/sysinfo
    ucidef_set_interface_lan 'eth0'
    ucidef_set_interface_wan 'eth1' 'pppoe'
    board_config_flush
) && [ -s "$BOARD_TMP" ] && mv "$BOARD_TMP" /etc/board.json || echo "WARNING: could not update /etc/board.json"

# 2. PERFORMANCE
# RPS and IRQ pinning: /usr/libexec/platform/packet-steering.sh (step 0), which the
# packet_steering service runs instead of OpenWrt's generic steering, whatever this
# option says. '0' just records that the generic algorithm is not used. Kernel limits:
# /etc/sysctl.d/90-net-tuning.conf (step 0).
uci set network.globals=globals
uci set network.globals.packet_steering='0'
uci -q delete network.globals.steering_flows

# Flow offloading off so every packet goes through the full stack.
# (Software offloading can coexist with SQM; see README if CPU load is too high.)
uci set firewall.@defaults[0].flow_offloading='0'
uci set firewall.@defaults[0].flow_offloading_hw='0'

# MSS clamping on the WAN zone: PPPoE lowers the MTU to 1492 (stock default, made explicit)
WAN_ZONE=$(uci -q -X show firewall | sed -n "s/^firewall\.\([^.]*\)\.name='wan'$/\1/p" | head -n1)
[ -n "$WAN_ZONE" ] && uci set firewall."$WAN_ZONE".mtu_fix='1'

# irqbalance would undo the manual IRQ pinning
if [ -x /etc/init.d/irqbalance ]; then
    /etc/init.d/irqbalance stop
    /etc/init.d/irqbalance disable
fi

# 3. SQM (FTTH plan 1000/50 Mbps, shaped to 950/50)
# Upload measures ~55 Mbps (the ISP provisions a little above the plan), so 50 is ~90%
# of the real rate. If your upload measures only ~50 with SQM off, use ~45000 instead.
# Shaped on the PPP device 'pppoe-wan', not on eth1: on eth1 cake would see PPPoE frames
# and its 'nat' lookup (per-host fairness on download) would not work.
[ -f /etc/config/sqm ] || touch /etc/config/sqm
uci -q delete sqm.eth1      # section name used by older versions of this script
uci -q delete sqm.wan
uci set sqm.wan=queue
uci set sqm.wan.enabled='1'
uci set sqm.wan.interface='pppoe-wan'
uci set sqm.wan.download='950000'
uci set sqm.wan.upload='50000'
uci set sqm.wan.qdisc='cake'
uci set sqm.wan.script='piece_of_cake.qos'
# Overhead: on pppoe-wan cake sees bare IP packets, so all framing must be counted:
# 38 Ethernet (preamble+IFG+header+FCS) + 8 PPPoE = 46, +4 with a VLAN tag = 50.
SQM_OVERHEAD=46
[ -n "$WAN_VLAN" ] && SQM_OVERHEAD=50
uci set sqm.wan.linklayer='ethernet'
uci set sqm.wan.overhead="$SQM_OVERHEAD"
uci set sqm.wan.linklayer_advanced='1'
uci set sqm.wan.tcMPU='84'
# Advanced cake options:
#   nat           -> look up conntrack so fairness is per internal host, not per WAN IP
#   wash          -> clear DSCP marks inside cake
#   dual-*host    -> fair share per host first, then per flow
#   ack-filter    -> drop redundant ACKs on the narrow upload side (egress only)
#   ingress       -> (download side) count dropped packets against the shaper, the
#                    recommended cake mode when shaping on the IFB after the bottleneck
# squash_dscp/squash_ingress: with piece_of_cake (always 'besteffort') they only add
# 'wash' / 'besteffort' to the ingress cake, which the options below already contain.
uci set sqm.wan.qdisc_advanced='1'
uci set sqm.wan.squash_dscp='1'
uci set sqm.wan.squash_ingress='1'
uci set sqm.wan.qdisc_really_really_advanced='1'
uci set sqm.wan.iqdisc_opts='nat wash dual-dsthost ingress'
uci set sqm.wan.eqdisc_opts='nat wash dual-srchost ack-filter'

# 4. DHCP (pool and lease time from SETTINGS)
uci set dhcp.lan.leasetime="$DHCP_LEASETIME"
uci set dhcp.lan.start="$DHCP_START"
uci set dhcp.lan.limit="$DHCP_LIMIT"

# 5. IPv6 OFF
uci -q delete network.wan6
uci -q delete network.globals.ula_prefix
uci -q delete network.lan.ip6assign
uci set network."$BR_SEC".ipv6='0'
WAN_SEC=$(dev_section eth1)
uci set network."$WAN_SEC".ipv6='0'
# The VLAN device would still get a link-local IPv6 address: declare it explicitly
# (the same 8021q section LuCI writes) so the option can be set on it too.
if [ -n "$WAN_VLAN" ]; then
    VLAN_SEC=$(dev_section "eth1.$WAN_VLAN")
    uci set network."$VLAN_SEC".type='8021q'
    uci set network."$VLAN_SEC".ifname='eth1'
    uci set network."$VLAN_SEC".vid="$WAN_VLAN"
    uci set network."$VLAN_SEC".ipv6='0'
fi
# wan6 is gone; drop it from the firewall's wan zone as well
[ -n "$WAN_ZONE" ] && uci -q del_list firewall."$WAN_ZONE".network='wan6'
for opt in ra ra_flags ra_slaac dhcpv6 ra_management ndp; do
    uci -q delete dhcp.lan.$opt
done

# DNS over HTTPS is no longer part of the setup. https-dns-proxy saves its dnsmasq
# changes in /etc/config/dhcp (noresolv + server 127.0.0.1#505x); after an upgrade with
# "Keep settings" to an image without it, those would leave dnsmasq with no upstream.
# Undo them the way https-dns-proxy's own stop does, unless the proxy is still installed.
if [ ! -x /etc/init.d/https-dns-proxy ]; then
    for sec in $(uci -q -X show dhcp | sed -n "s/^dhcp\.\([^.=]*\)=dnsmasq$/\1/p"); do
        bak=$(uci -q get dhcp."$sec".doh_backup_noresolv)
        if [ "$bak" = "-1" ]; then
            uci -q delete dhcp."$sec".noresolv
        elif [ -n "$bak" ]; then
            uci set dhcp."$sec".noresolv="$bak"
        fi
        uci -q delete dhcp."$sec".doh_backup_noresolv
        for v in $(uci -q get dhcp."$sec".doh_server); do
            uci -q del_list dhcp."$sec".server="$v"
        done
        uci -q delete dhcp."$sec".doh_server
        for v in $(uci -q get dhcp."$sec".doh_backup_server); do
            uci add_list dhcp."$sec".server="$v"
        done
        uci -q delete dhcp."$sec".doh_backup_server
    done
fi

# odhcpd: only disable it if it is NOT the DHCPv4 server. If it is (maindhcp=1),
# disabling it would leave the LAN without DHCP after the IP change.
if [ "$(uci -q get dhcp.odhcpd.maindhcp)" = "1" ]; then
    echo "odhcpd is the DHCPv4 server (maindhcp=1); leaving it enabled"
elif [ -x /etc/init.d/odhcpd ]; then
    /etc/init.d/odhcpd stop
    /etc/init.d/odhcpd disable
fi

# 6. SYSTEM & TIME (UTC+3)
uci set system.@system[0].hostname="$ROUTER_HOSTNAME"
uci set system.@system[0].zonename='Europe/Istanbul'
uci set system.@system[0].timezone='<+03>-3'

# 7. SECURITY: SSH ONLY ON LAN
# Anonymous-section syntax works whether the section is named 'main' or not.
# The option is 'Interface' (capital I); dropbear's init re-binds on every lan ifup.
if uci -q get dropbear.@dropbear[0] >/dev/null; then
    uci set dropbear.@dropbear[0].Interface='lan'
    uci -q delete dropbear.@dropbear[0].interface   # unknown lowercase leftover from older versions of this script
fi

# 8. ATTENDED SYSUPGRADE: no background checks (only if the package is installed)
if uci -q get attendedsysupgrade.client >/dev/null; then
    uci set attendedsysupgrade.client.login_check_for_upgrades='0'
fi

# 9. COMMIT
for cfg in network dhcp firewall system sqm dropbear attendedsysupgrade; do
    [ -f /etc/config/$cfg ] && uci commit $cfg
done

if [ -x /etc/init.d/sqm ]; then
    /etc/init.d/sqm enable
else
    echo "WARNING: sqm-scripts not installed (luci-app-sqm missing?), SQM will not run"
fi

# 10. APPLY (live system only)
# During first boot uci-defaults runs before netifd; services start normally afterwards.
if pidof netifd >/dev/null; then
    [ -x /etc/init.d/sysctl ] && /etc/init.d/sysctl restart
    [ -x /etc/init.d/packet_steering ] && /etc/init.d/packet_steering restart
    /etc/init.d/system reload          # hostname + timezone
    /etc/init.d/dropbear restart
    /etc/init.d/firewall reload
    # Last: this drops the current SSH session (LAN IP changes). dnsmasq, dropbear
    # and sqm follow automatically through their interface triggers.
    /etc/init.d/network restart
fi

exit 0
