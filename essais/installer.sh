#!/bin/sh
# Dans le conteneur d'essai, en root : attend les fichiers posés par l'image, installe Nextcloud (SQLite), pose les réglages
# d'aperçus. $MDP : mot de passe d'essai, jamais affiché.
set -eu
cd /var/www/html
occ() { setpriv --reuid=www-data --regid=www-data --clear-groups php occ --no-ansi --no-interaction "$@"; }
i=0
# L'entrypoint copie Nextcloud puis lance Apache : on attend Apache, pas seulement les fichiers.
until curl -s -o /dev/null http://localhost/status.php; do
    i=$((i + 1))
    [ "$i" -le 150 ] || { echo "INSTALLATION_KO Apache muet"; exit 1; }
    sleep 2
done
# Données sous /tmp : avec un stockage LOCAL, Nextcloud donne à ffmpeg le chemin du fichier sous data/, que l'enveloppe
# refuse (voulu). Avec un stockage objet, il lui donne une copie sous /tmp : c'est ce cas que l'on reproduit.
install -d -o www-data -g www-data -m 0770 /tmp/donnees
occ maintenance:install --database=sqlite --data-dir=/tmp/donnees --admin-user=essai --admin-pass="$MDP" > /tmp/installation.log 2>&1 ||
    { echo "INSTALLATION_KO"; tail -n 5 /tmp/installation.log; exit 1; }
occ config:system:set preview_ffmpeg_path --value=/usr/local/bin/ffmpeg > /dev/null
occ config:system:set preview_ffprobe_path --value=/usr/local/bin/ffprobe > /dev/null
occ config:system:set preview_max_x --value=2048 --type=integer > /dev/null
occ config:system:set preview_max_y --value=2048 --type=integer > /dev/null
occ status | sed -n 's/^  - versionstring: /NEXTCLOUD /p'
