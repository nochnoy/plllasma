<?php
/**
 * Проверка пути до YouTube: прокси, watch-страница с метаданными, превью.
 * Ровно то, что делает сайт при ютубизации сообщения, только с печатью на экран.
 *
 * Употребление: php scripts/test-youtube-proxy.php [<video_id>]
 * (по умолчанию dQw4w9WgXcQ)
 *
 * Код возврата: 0 — всё скачалось, 1 — нет (причина напечатана).
 */

// Меняем рабочую директорию на api/ для корректной работы main.php
chdir(__DIR__ . '/../api');

require_once 'include/main.php';
require_once 'include/functions-attachments.php';

$videoId = $argv[1] ?? 'dQw4w9WgXcQ';

global $youtubeProxyHost, $youtubeProxyPort, $youtubeProxyUser, $youtubeProxyPassword;

echo "=== Проверка пути до YouTube (video $videoId) ===\n";
if (!empty($youtubeProxyHost)) {
    echo "Прокси: {$youtubeProxyHost}:" . intval($youtubeProxyPort)
        . (empty($youtubeProxyUser) ? ", без авторизации" : ", с авторизацией") . "\n";
} else {
    echo "Прокси НЕ настроен — запросы пойдут напрямую (из РФ так не работает)\n";
}

$ok = true;

echo "— watch-страница и метаданные: ";
$playerResponse = getYouTubePlayerResponse($videoId);
$info = extractYouTubeVideoInfo($playerResponse);
if ($info && $info['title'] !== '') {
    echo "ok — «{$info['title']}», {$info['duration']} сек\n";
} else {
    echo "НЕ СКАЧАЛАСЬ (см. " . __DIR__ . "/../logs/youtube.log)\n";
    $ok = false;
}

echo "— превью (mqdefault): ";
$content = fetchYouTubeThumbnail($videoId);
if ($content !== null && substr($content, 0, 3) === "\xFF\xD8\xFF") {
    echo "ok, JPEG " . strlen($content) . " байт\n";
} else {
    echo "НЕ СКАЧАЛОСЬ\n";
    $ok = false;
}

if ($ok) {
    echo "\nВсё скачалось — путь до YouTube рабочий\n";
} elseif (empty($youtubeProxyHost)) {
    echo "\nПуть не работает, а прокси не настроен: заполни \$youtubeProxy* в plllasma-passwords.php\n"
        . "(на проде мост ставится комплектом vpn/ — см. vpn/README.md)\n";
} else {
    echo "\nПуть не работает при настроенном прокси — проверь туннель:\n"
        . "  systemctl status plllasma-vpn-openvpn plllasma-vpn-socks plllasma-vpn-netns\n"
        . "  ip netns exec plllasma-vpn curl -4 -s --max-time 15 https://api.ipify.org\n"
        . "(раздел «Если не поднялось» в vpn/README.md)\n";
}

exit($ok ? 0 : 1);
