#!/usr/bin/env bash
# Поднимает сетевую обвязку для VPN-туннеля plllasma: network namespace
# plllasma-vpn с veth-парой и NAT. Внутри namespace живут WireGuard-туннель
# до hidemy.name (юнит plllasma-vpn-wg) и SOCKS5-мост microsocks (юнит plllasma-vpn-socks);
# PHP достукивается до моста по 10.205.0.2:1080, и через туннель уходит только
# трафик YouTube-запросов. Маршрутизация основного namespace не трогается вовсе.
#
#     основной ns                          netns plllasma-vpn
#   ┌───────────────┐                   ┌────────────────────────────────────┐
#   │ PHP (curl)    │ ──socks5────────▶ │ microsocks 10.205.0.2:1080         │
#   │ veth-pllvpn   │                   │ veth0 10.205.0.2                   │
#   │  10.205.0.1   │ ◀────veth───────▶ │   └─ wg0 ─ WireGuard ─▶ hidemy     │
#   └───────────────┘                   └────────────────────────────────────┘
#
# Идемпотентен: повторный запуск досоздаёт только недостающее.
# Запуск: sudo vpn/netns-up.sh — обычно через plllasma-vpn-netns.service.

set -euo pipefail

NS=plllasma-vpn
VETH_HOST=veth-pllvpn
VETH_NS=veth0
HOST_IP=10.205.0.1
NS_IP=10.205.0.2
SUBNET=10.205.0.0/30

[[ $EUID -eq 0 ]] || { echo "Запусти от root: sudo $0" >&2; exit 1; }

# 1. Namespace
ip netns list | awk '{print $1}' | grep -qx "$NS" || ip netns add "$NS"

# 2. veth-пара между основным ns и namespace туннеля
if ! ip link show "$VETH_HOST" >/dev/null 2>&1; then
    ip link add "$VETH_HOST" type veth peer name "$VETH_NS"
    ip link set "$VETH_NS" netns "$NS"
fi
ip addr replace "$HOST_IP/30" dev "$VETH_HOST"
ip link set "$VETH_HOST" up

ip netns exec "$NS" ip addr replace "$NS_IP/30" dev "$VETH_NS"
ip netns exec "$NS" ip link set "$VETH_NS" up
ip netns exec "$NS" ip link set lo up
ip netns exec "$NS" ip route replace default via "$HOST_IP"
# IPv6 внутри namespace выключаем: туннель v4, и curl не должен тратить
# свои таймауты на AAAA-записи, до которых всё равно не доберётся
ip netns exec "$NS" sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1

# 3. DNS namespace'а: серверы из основного resolv.conf — но не localhost-стабы
# (systemd-resolved на 127.0.0.53 через veth не виден); если в конфиге одни
# стабы или пусто — публичные
mkdir -p "/etc/netns/$NS"
mapfile -t DNS < <(awk '$1=="nameserver"{print $2}' /etc/resolv.conf \
    | grep -E '^[0-9]+(\.[0-9]+){3}$' | grep -v '^127\.' | head -2)
[[ ${#DNS[@]} -gt 0 ]] || DNS=(8.8.8.8 1.1.1.1)
printf 'nameserver %s\n' "${DNS[@]}" > "/etc/netns/$NS/resolv.conf"

# 4. Перенаправление и NAT: пакеты туннеля до сервера hidemy.name (рукопожатия
# WireGuard) выходят из namespace наружу через основной интерфейс, остальные пакеты
# из namespace до подъёма wg0 идут тем же путём, после подъёма — всё через wg0
sysctl -qw net.ipv4.ip_forward=1
echo 'net.ipv4.ip_forward = 1' > /etc/sysctl.d/99-plllasma-vpn.conf

WAN_IF=$(ip -o route get 8.8.8.8 | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)
[[ -n $WAN_IF ]] || { echo "Не нашёл внешний интерфейс: нет маршрута до 8.8.8.8" >&2; exit 1; }

iptables -t nat -C POSTROUTING -s "$SUBNET" ! -d "$SUBNET" -o "$WAN_IF" -j MASQUERADE 2>/dev/null || \
    iptables -t nat -A POSTROUTING -s "$SUBNET" ! -d "$SUBNET" -o "$WAN_IF" -j MASQUERADE
iptables -C FORWARD -s "$SUBNET" -j ACCEPT 2>/dev/null || \
    iptables -A FORWARD -s "$SUBNET" -j ACCEPT
iptables -C FORWARD -d "$SUBNET" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
    iptables -A FORWARD -d "$SUBNET" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

echo "netns $NS готов: $VETH_HOST $HOST_IP <-> $NS_IP ($VETH_NS), NAT через $WAN_IF"
