#!/usr/bin/env bash
# Поднять/опустить WireGuard-туннель внутри netns plllasma-vpn:
#   plllasma-vpn-wg up | plllasma-vpn-wg down
# Конфиг: /etc/wireguard/plllasma-vpn.conf (кладёт install.sh).
#
# Конфиги с обфускацией AmneziaWG (параметры Jc/Jmin/S1/... в [Interface]) понимает
# только awg-quick, а он же понимает и простой WireGuard-конфиг — поэтому берём
# awg-quick, когда он установлен, и wg-quick в остальном.
#
# Если конфиг с обфускацией и на борту есть amneziawg-go — направляем awg-quick в
# юзерспейс принудительно: in-tree plain-модуль (ядро >= 5.6) создаст интерфейс, но
# Jc-параметры не поймёт, а собственный fallback awg-quick срабатывает только когда
# интерфейс создать вовсе не удалось. С юзерспейсом поведение детерминированное.
CONF=/etc/wireguard/plllasma-vpn.conf

Q=wg-quick
command -v awg-quick >/dev/null 2>&1 && Q=awg-quick

if grep -qiE '^[[:space:]]*Jc[[:space:]]*=' "$CONF" && command -v amneziawg-go >/dev/null 2>&1; then
    export WG_QUICK_USERSPACE_IMPLEMENTATION=amneziawg-go
fi

case "${1:-}" in
    up|down) ;;
    *) echo "Употребление: $0 {up|down}  (туннель: $CONF, утилита: $Q)" >&2; exit 2 ;;
esac

exec ip netns exec plllasma-vpn "$Q" "$1" "$CONF"
