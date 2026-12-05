FROM alpine:3.22

# dnsmasq: DHCP + DNS for the PS5 side
# iptables: NAT/forwarding rules (nf_tables backend, same as the host)
# iproute2: assigning the LAN address
# networkmanager-cli: telling the host's NetworkManager to leave eth0 alone
# conntrack-tools: lets Lab Monitor list live NAT flows (`conntrack -L`)
RUN apk add --no-cache dnsmasq iptables iproute2 networkmanager-cli conntrack-tools

COPY dnsmasq.conf /etc/dnsmasq.conf
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
