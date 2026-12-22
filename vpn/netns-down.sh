#!/usr/bin/env bash
# Разбирает то, что поднял netns-up.sh (схема — в шапке того файла).
# Юниты wg и socks systemd гасит раньше (Requires на plllasma-vpn-netns),
# так что к этому моменту namespace пуст. Файл /etc/sysctl.d/99-plllasma-vpn.conf
# не удаляется: включённый ip_forward безвреден, а после повторного «up» снова
# пригодится.
set -euo pipefail

NS=plllasma-vpn
SUBNET=10.205.0.0/30

[[ $EUID -eq 0 ]] || { echo "Запусти от root: sudo $0" >&2; exit 1; }

WAN_IF=$(ip -o route get 8.8.8.8 | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1 || true)
if [[ -n ${WAN_IF:-} ]]; then
    iptables -t nat -D POSTROUTING -s "$SUBNET" ! -d "$SUBNET" -o "$WAN_IF" -j MASQUERADE 2>/dev/null || true
fi
iptables -D FORWARD -s "$SUBNET" -j ACCEPT 2>/dev/null || true
iptables -D FORWARD -d "$SUBNET" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true

ip netns del "$NS" 2>/dev/null || true   # veth-пара умирает вместе с namespace
rm -rf "/etc/netns/$NS"

echo "netns $NS разобран"
