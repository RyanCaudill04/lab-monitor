#!/bin/sh
# Turns the Pi into a router: WAN = Wi-Fi, LAN = ethernet (any wired device).
# Everything is applied on start and removed on stop, so `docker compose down`
# returns the host to how it was.
set -eu

LAN_IF="${LAN_IF:-eth0}"
WAN_IF="${WAN_IF:-wlan0}"
LAN_ADDR="${LAN_ADDR:-192.168.50.1/24}"
LAN_NET="${LAN_NET:-192.168.50.0/24}"

log() { echo "[router] $*"; }

# Add (-I) a rule only if it isn't there yet, or delete it if it is.
rule() {
  action=$1 table=$2 chain=$3; shift 3
  if iptables -t "$table" -C "$chain" "$@" 2>/dev/null; then
    [ "$action" = del ] && iptables -t "$table" -D "$chain" "$@"
  else
    [ "$action" = add ] && iptables -t "$table" -I "$chain" "$@"
  fi
  return 0
}

# Docker's FORWARD policy is DROP; DOCKER-USER is the chain Docker leaves for us.
FWD_CHAIN=DOCKER-USER
iptables -S DOCKER-USER >/dev/null 2>&1 || FWD_CHAIN=FORWARD

firewall() {
  rule "$1" nat    POSTROUTING -s "$LAN_NET" -o "$WAN_IF" -j MASQUERADE
  rule "$1" filter "$FWD_CHAIN" -i "$LAN_IF" -o "$WAN_IF" -j ACCEPT
  rule "$1" filter "$FWD_CHAIN" -i "$WAN_IF" -o "$LAN_IF" \
       -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
}

cleanup() {
  log "stopping: removing rules and returning $LAN_IF to NetworkManager"
  [ -n "${DNSMASQ_PID:-}" ] && kill "$DNSMASQ_PID" 2>/dev/null || true
  firewall del
  ip addr del "$LAN_ADDR" dev "$LAN_IF" 2>/dev/null || true
  nmcli device set "$LAN_IF" managed yes 2>/dev/null || true
  exit 0
}
trap cleanup TERM INT

# 1. Wait for the ethernet port to exist.
until [ -e "/sys/class/net/$LAN_IF" ]; do log "waiting for $LAN_IF"; sleep 2; done

# 2. Stop NetworkManager trying to get a DHCP address *from* the PS5.
#    (runtime only -- it is handed back in cleanup and resets on reboot)
if nmcli device set "$LAN_IF" managed no 2>/dev/null; then
  log "NetworkManager released $LAN_IF"
else
  log "WARNING: could not reach NetworkManager over D-Bus; it may fight over $LAN_IF"
fi

# 3. Give the Pi its LAN address.
ip link set "$LAN_IF" up
ip addr replace "$LAN_ADDR" dev "$LAN_IF"
log "$LAN_IF = $LAN_ADDR"

# 4. Routing between interfaces must be on (Docker normally enables it).
if [ "$(cat /proc/sys/net/ipv4/ip_forward)" != 1 ]; then
  echo 1 > /proc/sys/net/ipv4/ip_forward 2>/dev/null \
    || log "WARNING: net.ipv4.ip_forward is 0 and could not be set"
fi

# 5. NAT + forwarding rules.
firewall add
log "NAT $LAN_NET -> $WAN_IF enabled (forward chain: $FWD_CHAIN)"

# 6. DHCP + DNS for the PS5.
mkdir -p /var/lib/misc
dnsmasq --keep-in-foreground --conf-file=/etc/dnsmasq.conf &
DNSMASQ_PID=$!
log "dnsmasq started (pid $DNSMASQ_PID)"
wait "$DNSMASQ_PID"
cleanup
