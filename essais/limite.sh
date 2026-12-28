#!/bin/bash
# Dans un conteneur à part, sans Nextcloud installé, en root : la limite de 30 s vise les demandes d'aperçu et elles seules,
# même quand OPcache compile OC.php pendant l'une d'elles. Une page d'essai porte les VRAIES lignes d'OC.php, puis tourne.
#   bash limite.sh          environ 3 min. Le témoin ROUGE retire la ligne max_input_time : tout le site est alors limité.
set -eu
CONF=/etc/apache2/conf-enabled/apercus-limite.conf
W=/var/www/html
ko=0
verdict() { # <nom> <attendu> <lu>
    if [ "$2" = "$3" ]; then echo "OK    $1"; else echo "ECHEC $1 : attendu [$2], lu [$3]"; ko=1; fi
}
debut=$(grep -n "if (intval(@ini_get('max_execution_time')" /usr/src/nextcloud/lib/OC.php | cut -d: -f1)
fin=$(grep -n "@set_time_limit(max(" /usr/src/nextcloud/lib/OC.php | cut -d: -f1)
[ -n "$debut" ] && [ -n "$fin" ] && [ $((fin - debut)) -lt 20 ] || { echo "ECHEC lignes d'OC.php introuvables"; exit 1; }
mkdir -p $W/lib
{ echo '<?php'; sed -n "${debut},$((fin + 1))p" /usr/src/nextcloud/lib/OC.php; } > $W/lib/oc.php
php -l $W/lib/oc.php > /dev/null
cat > $W/index.php << 'P'
<?php
// Tourne 36 s de processeur : « coupee » si PHP l'arrête avant.
require __DIR__ . '/lib/oc.php';
$fini = false;
register_shutdown_function(function () use (&$fini): void { echo $fini ? "\nentiere\n" : "\ncoupee\n"; });
$cpu = function (): float { $r = getrusage(); return $r['ru_utime.tv_sec'] + $r['ru_stime.tv_sec']; };
$t = $cpu();
while ($cpu() - $t < 36) { for ($i = 0; $i < 100000; $i++) { $x = sqrt($i); } }
$fini = true;
P
cp $W/index.php $W/remote.php
relancer() { # OPcache vide
    apachectl stop > /dev/null 2>&1 || true
    sleep 2
    apachectl start > /dev/null 2>&1
    sleep 2
}
lire() { curl -s -m 170 "http://localhost/$1" | tail -n 1; }
# paire <première adresse> <seconde> : compilé par la première ; rend les deux résultats.
paire() { relancer; a=$(lire "$1"); echo "$a $(lire "$2")"; }
APERCU='index.php/core/preview?fileId=1'
verdict "compilé par un aperçu : aperçu coupé, page ordinaire entière" "coupee entiere" "$(paire "$APERCU" index.php/apps/files/)"
verdict "compilé par une page : page entière, aperçu coupé" "entiere coupee" "$(paire index.php/login "$APERCU")"
verdict "un fichier nommé preview.mp4 se télécharge sans limite" entiere "$(lire remote.php/dav/files/a/preview.mp4)"
sed -i '/^php_admin_value max_input_time/d' "$CONF"
verdict "ROUGE sans max_input_time : la limite gagne tout le site" "coupee coupee" "$(paire "$APERCU" index.php/apps/files/)"
[ "$ko" = 0 ] && echo LIMITE_OK
exit "$ko"
