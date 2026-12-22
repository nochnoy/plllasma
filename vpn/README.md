# VPN-мост до YouTube

Превью YouTube-видео сайт скачивает сам (см. `fetchYouTubeUrl` в
`api/include/functions-attachments.php`), но из России до YouTube не добраться:
запросы уходят через SOCKS5-прокси. Раньше прокси был купленный внешний — он умер.
Теперь туннель поднимается на самом сервере из подписки hidemy.name (WireGuard,
а против DPI из России — вариант с обфускацией AmneziaWG).

## Схема

hidemy.name — VPN по коду доступа: код вводится на их странице настройки и из него
генерируется конфиг WireGuard (`.conf`-файл). PHP curl с WireGuard сам по себе не
умеет, поэтому туннель поднимается на сервере и живёт в собственном network
namespace — маршрутизация сервера не трогается вовсе, через VPN уходит только то,
что PHP специально отправит в мост:

```
   основной ns (Apache/PHP)                netns plllasma-vpn
 ┌────────────────────────┐             ┌──────────────────────────────────┐
 │ PHP curl --socks5 ─────┼────────────▶│ microsocks  10.205.0.2:1080      │
 │                        │             │    │ DNS и CONNECT — через wg0   │
 │ veth-pllvpn 10.205.0.1 │◀──veth────▶ │ veth0 10.205.0.2                 │
 └────────────────────────┘             │    └─ wg0 ─ WireGuard ─▶ hidemy  │
                                        └──────────────────────────────────┘
```

- **plllasma-vpn-netns.service** — namespace, veth-пара, NAT (`vpn/netns-up.sh`);
- **plllasma-vpn-socks.service** — microsocks внутри namespace (локальный SOCKS5);
- **plllasma-vpn-wg.service** — туннель внутри namespace (`vpn/wg-updown.sh` →
  wg-quick/awg-quick по конфигу `/etc/wireguard/plllasma-vpn.conf`).

В `plllasma-passwords.php` (лежит уровнем выше корня сайта, в git не попадает) мост
выглядит как обычный прокси:

```php
$youtubeProxyHost = '10.205.0.2';
$youtubeProxyPort = 1080;
$youtubeProxyUser = '';   // microsocks без авторизации — снаружи veth недостижим
$youtubeProxyPassword = '';
```

Код PHP при этом не меняется: `fetchYouTubeUrl` и раньше умела SOCKS5. Если туннель
умер, запросы к YouTube быстро получают отказ и превью просто не грузится — ровно та
же деградация, что была с умершим внешним прокси. Очередь ютубизации (`cron-youtubize`)
допробует максимум три раза; после этого сообщение можно ютубизировать вручную
(`attachment-youtubize.php` — кнопка у сообщения).

## Установка

Нужны: root по SSH на сервере (Ubuntu, ставим через apt), активный код подписки
hidemy.name. Код на сервер заливается по SFTP, как и весь сайт — git там не нужен.

**1. Скачать конфиг туннеля.** Сайт hidemy.name из РФ открывается только из-под VPN
(подойдёт тот самый hidemyname на твоём компе). Открой страницу **«WireGuard for
Linux»** в их FAQ (`hidemy.name/ru/faq/vpn/vpn-installation-and-configuration/
third-party-applications/wireguard-for-linux/`; зеркала: hide.mn, fromthe.app),
введи код доступа и выбери вариант:

- **«WireGuard»** — самый простой, но из России UDP-хендшейки голого WireGuard часто
  режутся DPI — может не взлететь;
- **«С обфускацией (AmneziaWG 1.0 client)»** — тот же туннель с обфускацией протокола;
  для сервера в России рекомендую именно его (install.sh сам поставит amneziawg
  из PPA `amnezia/ppa`).

Нажми **«Скачать файлом»** — получишь `.conf`-файл.

**2. Собрать и залить папку `vpn/`.** Положи скачанный `.conf` в `vpn/hidemy/`
(имя файла любое), залей папку `vpn/` целиком по SFTP. Лучше всего — **не** в webroot
сайта (например, в `/root/vpn/`): в конфиге туннеля лежит приватный ключ. Если всё же
в корень сайта — ничего страшного, `vpn/.htaccess` запрещает доступ из веба ко всей
папке. В git `vpn/hidemy/` не попадает в любом случае (игнор).

**3. Установить:**

```bash
sudo bash vpn/install.sh
```

Запуск через `bash` — потому что exec-бит при заливке по SFTP не выживает; дальше его
проставляет сам `install.sh` (`install -m 755`). Скрипт ищет свои файлы и `vpn/hidemy/`
относительно самого себя, так что место папки на сервере не важно. Он определяет по
конфигу вариант (простой WG или AmneziaWG — по параметру `Jc`), ставит пакеты, собирает
microsocks, включает все три сервиса и в конце печатает `wg show` и внешний IP изнутри
туннеля — он должен отличаться от IP сервера. Если в `vpn/hidemy/` несколько `.conf`,
скрипт предложит выбрать. DNS-строку из конфига он вырезает: DNS в namespace свой,
его ставит `netns-up.sh`. Тонкость с AmneziaWG: если модуль ядра `awg` под ядро сервера
не собирается (бывает на старых ядрах), скрипт сам перескакивает на юзерспейс-туннель
`amneziawg-go` — ядро не трогается вовсе, остальной схеме всё равно, где туннель живёт.

Если bash вдруг спотыкается о `\r` — файлы при правке на Windows получили CRLF:
прогони `dos2unix vpn/*.sh` и повтори (в репозитории они хранятся с LF — за это
отвечает `.gitattributes`).

**4. Вписать мост в `plllasma-passwords.php`** (четыре строки выше — файл вне репозитория,
на сервере).

**5. Проверить путь целиком:**

```bash
php scripts/test-youtube-proxy.php dQw4w9WgXcQ
```

## Диагностика

```bash
systemctl status plllasma-vpn-netns plllasma-vpn-socks plllasma-vpn-wg
journalctl -u plllasma-vpn-wg -e            # поднять/опустить: systemctl restart/stop plllasma-vpn-wg

# главный индикатор — "latest handshake" в выводе (для AmneziaWG команда та же с awg)
ip netns exec plllasma-vpn wg show
ip netns exec plllasma-vpn awg show

# интерфейс и внешний IP изнутри namespace
ip netns exec plllasma-vpn ip -4 addr show wg0
ip netns exec plllasma-vpn curl -4 -s --max-time 15 https://api.ipify.org

# жив ли мост и открывает ли он сайты (должен вернуть 200)
curl -s --socks5-hostname 10.205.0.2:1080 -o /dev/null -w '%{http_code}\n' \
     --max-time 20 https://www.youtube.com/
```

### Если не поднялось

- **Handshake не появляется** (`wg show`/`awg show` пустой или `latest handshake` не
  обновляется, curl из namespace висит) — DPI хостинга режет протокол. Взять на той же
  странице вариант **«С обфускацией (AmneziaWG 1.0 client)»**, положить конфиг в
  `vpn/hidemy/` и запустить `install.sh` ещё раз — он пересоберёт туннель. Если и
  обфускация не проходит — сгенерировать конфиг другого сервера/локации.
- **«модуль ядра под это ядро не собрался»** — install.sh сам переходит на юзерспейс:
  собирает `amneziawg-go` (демон-туннель, ядро не трогает) и дальше `wg-updown`
  направляет `awg-quick` в него через `WG_QUICK_USERSPACE_IMPLEMENTATION`. Для сборки
  Go скачивается с go.dev — если сервер его не отдаёт, скачай tarball руками:
  `curl -o /tmp/go.tgz https://go.dev/dl/go1.23.4.linux-amd64.tar.gz && tar -C /usr/local -xzf /tmp/go.tgz`
  и повтори `install.sh`. Юзерспейсу нужен `/dev/net/tun` (на KVM-VPS он есть).
- **`Unable to resolve host` / endpoint не резолвится** — DNS хостинга отравлен.
  Прописать IP прямо в `/etc/wireguard/plllasma-vpn.conf`:
  `Endpoint = имя:порт` → `Endpoint = IP:порт` (IP узнать с машины, где VPN работает:
  `nslookup <имя>`), затем `systemctl restart plllasma-vpn-wg`.
- **«rw init: Address not found» / странный конфиг** — в `vpn/hidemy/` попал не тот
  файл: конфиг должен быть клиентским (с `Address` и `PrivateKey`).

### Смена сервера hidemy.name

Сгенерировать на той же странице конфиг другой локации («Скачать файлом»), положить
в `vpn/hidemy/`, залить по SFTP, снова `sudo bash vpn/install.sh` (если конфигов
несколько — выбрать), затем `systemctl restart plllasma-vpn-wg`.

### Как это связано с остальным сайтом

Единственная точка, где сайт ходит на YouTube, — `fetchYouTubeUrl` (watch-страница,
превью, storyboard); всё остальное (S3, сторонние API) — напрямую. Аттачмент, чьё
превью не скачалось, удаляется и сообщение живёт без превью.
