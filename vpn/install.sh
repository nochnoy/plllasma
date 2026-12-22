#!/usr/bin/env bash
# Установка VPN-моста до YouTube на прод-сервере (root, Ubuntu).
#
# Туннель — WireGuard (или обфусцированный AmneziaWG) до hidemy.name: конфиг
# генерируется со страницы «WireGuard for Linux» их FAQ по коду доступа и кладётся
# в vpn/hidemy/. Скрипт сам определит по конфигу, какой вариант скачан (по параметру
# обфускации Jc), поставит нужные пакеты — wireguard либо amneziawg из PPA
# amnezia/ppa, — соберёт microsocks, разложит скрипты и юниты и включит три сервиса:
# netns -> socks -> wg.
#
# Git на сервере не нужен: папку vpn/ целиком заливаешь по SFTP куда угодно
# (хоть в корень сайта) и запускаешь. Скрипт ищет свои файлы и vpn/hidemy/
# относительно самого себя.
#
# Употребление: sudo bash vpn/install.sh
# (через bash — потому что exec-бит при заливке по SFTP не выживает)

set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_SRC="$REPO_DIR/vpn/hidemy"
WG_CONF=/etc/wireguard/plllasma-vpn.conf

[[ $EUID -eq 0 ]] || { echo "Запусти от root: sudo bash $0" >&2; exit 1; }

# Если прошлая установка оборвалась на полпути (например, не собравшийся dkms),
# dpkg остаётся в поломанном состоянии и ЛЮБОЙ apt падает с «dpkg returned an error
# code (1)». Чиним до того, как что-то ставить.
heal_dpkg() {
    [[ -z $(dpkg --audit 2>/dev/null) ]] && return 0
    echo "  dpkg в поломанном состоянии после прошлой установки — чиню"
    DEBIAN_FRONTEND=noninteractive dpkg --configure -a || true
    if [[ -n $(dpkg --audit 2>/dev/null) ]]; then
        echo "  configure не помог — снимаю недоставившиеся пакеты amneziawg"
        DEBIAN_FRONTEND=noninteractive dpkg -r --force-depends amneziawg amneziawg-dkms amneziawg-tools 2>/dev/null || true
        DEBIAN_FRONTEND=noninteractive apt-get install -f -y
    fi
    [[ -z $(dpkg --audit 2>/dev/null) ]] || {
        echo "Починить dpkg не вышло — разбирайся по выводу выше: sudo dpkg --configure -a" >&2
        exit 1
    }
}

echo "— Пакеты: iptables, curl, git, gcc, make"
heal_dpkg
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq iptables curl git gcc make libc6-dev

echo "— Собираю microsocks (крошечный SOCKS5-сервер, один C-файл)"
BUILD_DIR=$(mktemp -d)
trap 'rm -rf "$BUILD_DIR"' EXIT
git clone -q --depth 1 https://github.com/rofl0r/microsocks "$BUILD_DIR/microsocks"
make -C "$BUILD_DIR/microsocks" -j"$(nproc)" >/dev/null
install -m 755 "$BUILD_DIR/microsocks/microsocks" /usr/local/bin/microsocks

echo "— Конфиг туннеля из vpn/hidemy/"
if [[ ! -d $BUNDLE_SRC ]]; then
    echo "Нет папки $BUNDLE_SRC." >&2
    echo "Скачай конфиг со страницы «WireGuard for Linux» FAQ hidemy.name (зеркала" >&2
    echo "hide.mn / fromthe.app; сам сайт открывается только из-под VPN): введи код" >&2
    echo "доступа, выбери вариант → «Скачать файлом» и положи файл в vpn/hidemy/" >&2
    echo "(см. vpn/README.md)." >&2
    exit 1
fi
mapfile -t CONF_FILES < <(find "$BUNDLE_SRC" -maxdepth 1 -name '*.conf' | sort)
if [[ ${#CONF_FILES[@]} -eq 0 ]]; then
    echo "В $BUNDLE_SRC нет ни одного .conf — скачай конфиг со страницы «WireGuard for" >&2
    echo "Linux» кабинета hidemy.name («Скачать файлом») и положи его туда (vpn/README.md)." >&2
    exit 1
fi
CHOSEN="${CONF_FILES[0]}"
if [[ ${#CONF_FILES[@]} -gt 1 ]]; then
    echo "В vpn/hidemy/ несколько конфигов — выбери, какой ставить:"
    select CHOSEN_NAME in "${CONF_FILES[@]##*/}"; do
        [[ -n $CHOSEN_NAME ]] && CHOSEN="$BUNDLE_SRC/$CHOSEN_NAME" && break
    done
fi
echo "  конфиг: ${CHOSEN##*/}"

# Юзерспейс-туннель AmneziaWG: собирает amneziawg-go и кладёт в PATH. Нужно, когда
# модуль ядра awg под это ядро не собирается (старые ядра вроде 5.4) — ядро не трогает
# вовсе, работает через /dev/net/tun. Go берётся с go.dev; если хостинг его не отдаёт,
# скачай tarball вручную и распакуй в /usr/local/go (пути в сообщении об ошибке).
install_amneziawg_go() {
    command -v amneziawg-go >/dev/null 2>&1 && return 0
    echo "  собираю amneziawg-go (юзерспейс-туннель)"
    if [[ ! -x /usr/local/go/bin/go ]]; then
        GO_VER=1.23.4
        curl -fsSL -o "$BUILD_DIR/go.tgz" "https://go.dev/dl/go${GO_VER}.linux-amd64.tar.gz" && \
            { rm -rf /usr/local/go; tar -C /usr/local -xzf "$BUILD_DIR/go.tgz"; } || {
            echo "Go не скачался (go.dev недоступен с сервера). Скачай tarball на машине," >&2
            echo "где VPN работает, и залей по SFTP, затем повтори install.sh:" >&2
            echo "  https://go.dev/dl/go${GO_VER}.linux-amd64.tar.gz -> распаковать в /usr/local" >&2
            echo "  (должен получиться каталог /usr/local/go с bin/go внутри)" >&2
            exit 1
        }
    fi
    git clone -q --depth 1 https://github.com/amnezia-vpn/amneziawg-go "$BUILD_DIR/amneziawg-go"
    GOPROXY=https://proxy.golang.org,direct /usr/local/go/bin/go build -C "$BUILD_DIR/amneziawg-go" \
        -trimpath -o /usr/local/bin/amneziawg-go . || {
        echo "amneziawg-go не собрался — см. ошибку выше." >&2
        echo "Если не скачался Go (go.dev недоступен): curl -o /tmp/go.tgz" >&2
        echo "  https://go.dev/dl/go1.23.4.linux-amd64.tar.gz && tar -C /usr/local -xzf /tmp/go.tgz" >&2
        echo "и запусти install.sh ещё раз." >&2
        exit 1
    }
}

# amneziawg-tools (awg, awg-quick) — без метапакета amneziawg: тот Depends/Recommends
# amneziawg-dkms, который на старых ядрах не собирается и валит всю установку.
# Сначала честный apt с --no-install-recommends; если мета всё равно затягивается —
# скачиваем .deb tools'ов и ставим напрямую, мимо apt-резолвера.
install_awg_tools() {
    if DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends amneziawg-tools \
        && command -v awg-quick >/dev/null 2>&1; then
        return 0
    fi
    heal_dpkg
    echo "  apt тянет за tools метапакет amneziawg (а с ним dkms) — ставлю tools напрямую"
    (cd "$BUILD_DIR" && apt-get download amneziawg-tools >/dev/null \
        && dpkg -i --force-depends amneziawg-tools_*.deb >/dev/null) || {
        echo "amneziawg-tools не поставились — см. ошибки выше" >&2
        exit 1
    }
}

# Обфусцированный конфиг AmneziaWG отличаем по параметру Jc: нужны awg-quick и awg
# из amneziawg-tools, а сам туннель живёт либо в модуля ядра awg (amneziawg-dkms из
# PPA amnezia/ppa), либо — если модуль под это ядро не собирается — в юзерспейсе
# (amneziawg-go). Обычный WireGuard живёт в ядре (Ubuntu >= 20.04 через dkms) —
# хватает пакета wireguard.
WG_TOOL=wg
if grep -qiE '^[[:space:]]*Jc[[:space:]]*=' "$CHOSEN"; then
    echo "— Конфиг с обфускацией AmneziaWG: PPA amnezia/ppa"
    DEBIAN_FRONTEND=noninteractive apt-get install -y software-properties-common
    add-apt-repository -y ppa:amnezia/ppa
    apt-get update -qq
    WG_TOOL=awg
    if modprobe awg 2>/dev/null; then
        echo "  модуль awg уже в ядре"
        install_awg_tools
    elif command -v amneziawg-go >/dev/null 2>&1; then
        echo "  amneziawg-go уже собран — юзерспейс, ядро не трогаем"
        install_awg_tools
    elif DEBIAN_FRONTEND=noninteractive apt-get install -y dkms "linux-headers-$(uname -r)" \
        && DEBIAN_FRONTEND=noninteractive apt-get install -y amneziawg-tools amneziawg-dkms \
        && modprobe awg 2>/dev/null; then
        echo "  модуль awg собран (DKMS) и загружен"
    else
        echo "  модуль ядра под это ядро не собрался (ошибка выше) — юзерспейс amneziawg-go:"
        echo "  медленнее модуля, но для превьюшек скорости хватает с запасом. wg-updown"
        echo "  сам направит awg-quick в юзерспейс, юнит менять не нужно"
        heal_dpkg   # упавший dkms снова поломал dpkg — чиним и выносим пакет
        # heal снял и amneziawg-tools — возвращаем: awg/awg-quick нужны в юзерспейсе тоже
        install_awg_tools
        install_amneziawg_go
    fi
else
    echo "— Конфиг простого WireGuard: пакет wireguard"
    if ! DEBIAN_FRONTEND=noninteractive apt-get install -y wireguard; then
        heal_dpkg
        echo "wireguard не поставился (ошибка выше). На Ubuntu 20.04 он собирает модуль" >&2
        echo "wireguard-dkms под ядро; на ядрах >= 5.6 модуль уже в ядре и сборки не нужно." >&2
        exit 1
    fi
fi

install -d -m 700 "$(dirname "$WG_CONF")"
# DNS-строку из конфига вырезаем: DNS в namespace свой, его ставит netns-up.sh,
# а wg-quick на DNS-строке без resolvconf спотыкается
sed '/^[[:space:]]*DNS[[:space:]]*=/d' "$CHOSEN" > "$WG_CONF"
chmod 600 "$WG_CONF"
grep -qiE '^[[:space:]]*Address[[:space:]]*=' "$WG_CONF" || {
    echo "В конфиге нет строки Address = — это не клиентский конфиг hidemy?" >&2
    exit 1
}

echo "— Скрипты и systemd-юниты"
install -m 755 "$REPO_DIR/vpn/netns-up.sh"     /usr/local/sbin/plllasma-vpn-netns-up
install -m 755 "$REPO_DIR/vpn/netns-down.sh"   /usr/local/sbin/plllasma-vpn-netns-down
install -m 755 "$REPO_DIR/vpn/run-in-netns.sh" /usr/local/sbin/plllasma-vpn-run
install -m 755 "$REPO_DIR/vpn/wg-updown.sh"    /usr/local/sbin/plllasma-vpn-wg
install -m 644 "$REPO_DIR/vpn/"plllasma-vpn-*.service /etc/systemd/system/
systemctl daemon-reload

echo "— Запускаю сервисы"
systemctl enable plllasma-vpn-netns.service plllasma-vpn-socks.service plllasma-vpn-wg.service >/dev/null
# restart, а не start: при повторном запуске install.sh пересобирает всё начисто
systemctl restart plllasma-vpn-netns.service
systemctl restart plllasma-vpn-socks.service
systemctl restart plllasma-vpn-wg.service

echo
echo "Не забудь вписать мост в plllasma-passwords.php (лежит уровнем выше корня сайта):"
echo "    \$youtubeProxyHost = '10.205.0.2';"
echo "    \$youtubeProxyPort = 1080;"
echo "    \$youtubeProxyUser = '';"
echo "    \$youtubeProxyPassword = '';"
echo
echo "— Внешний IP изнутри туннеля (должен быть не IP сервера):"
if ip netns exec plllasma-vpn curl -4 -s --max-time 15 https://api.ipify.org; then
    echo
    echo "Туннель поднят. Дальше проверь сайт: php scripts/test-youtube-proxy.php <video_id>"
else
    echo
    echo "Туннель пока не работает — чаще всего DPI режет протокол: возьми конфиг"
    echo "«С обфускацией (AmneziaWG 1.0 client)», положи в vpn/hidemy/ и запусти"
    echo "install.sh ещё раз. Подробности — vpn/README.md, «Если не поднялось»."
fi
echo
echo "— Состояние туннеля ($WG_TOOL show):"
ip netns exec plllasma-vpn "$WG_TOOL" show || true
