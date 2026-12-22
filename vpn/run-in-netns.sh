#!/usr/bin/env bash
# Запускает команду внутри netns plllasma-vpn: plllasma-vpn-run <команда> [аргументы]
# Служит ExecStart'ом юнитам wg и socks: systemd вызывает скрипт, а не ip
# напрямую, чтобы не зависеть от того, лежит ли ip в /bin или /usr/sbin.
exec ip netns exec plllasma-vpn "$@"
