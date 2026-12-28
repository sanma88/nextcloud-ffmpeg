#!/bin/sh
# Dans le conteneur d'essai, en root : dépose les vidéos par WebDAV, demande leur image par HTTP comme un navigateur, et
# lit ses dimensions. Trois passages : ROUGE sans fournisseur vidéo, ROUGE sans ffmpeg, puis VERT.
set -eu
cd /var/www/html
occ() { setpriv --reuid=www-data --regid=www-data --clear-groups php occ --no-ansi --no-interaction "$@"; }
ko=0
verdict() { # <nom> <attendu> <lu>
    if [ "$2" = "$3" ]; then echo "OK    $1 : $3"; else echo "ECHEC $1 : attendu $2, lu $3"; ko=1; fi
}
fournisseurs() { # <nom>… : liste fermée de fournisseurs d'aperçus
    occ config:system:delete enabledPreviewProviders > /dev/null
    i=0
    for p in "$@"; do
        occ config:system:set enabledPreviewProviders "$i" --value="OC\\Preview\\$p" > /dev/null
        i=$((i + 1))
    done
    occ preview:cleanup > /dev/null 2>&1
    # PHP relit config.php au plus tard après opcache.revalidate_freq (60 s) : redémarrage doux d'Apache.
    apachectl -k graceful > /dev/null 2>&1
    sleep 2
}
demander() { # <fichier> : « code HTTP largeurxhauteur »
    code=$(curl -s -o /tmp/vignette -m 150 -w '%{http_code}' -u "essai:$MDP" \
        "http://localhost/index.php/core/preview?fileId=$(cat "/tmp/id-$1")&x=1024&y=1024&a=1&forceIcon=0")
    echo "$code $(php -r '$d = @getimagesize("/tmp/vignette"); echo $d ? "$d[0]x$d[1]" : "-";')"
}

for f in h264.mp4 courte.mp4 vp9.webm hdr-debout.mov illisible.mov; do
    # OC-FileId : identifiant sur 8 chiffres au moins, suivi de l'identifiant d'instance (« oc… »).
    curl -s -f -m 120 -o /dev/null -D /tmp/entetes -u "essai:$MDP" -T "/v/$f" \
        "http://localhost/remote.php/dav/files/essai/$f"
    tr -d '\r' < /tmp/entetes | sed -n 's/^[Oo][Cc]-[Ff]ile[Ii]d: 0*\([1-9][0-9]*\)oc.*/\1/p' > "/tmp/id-$f"
    [ -s "/tmp/id-$f" ] || { echo "VIGNETTES_KO dépôt de $f"; exit 1; }
done

fournisseurs PNG JPEG
for f in h264.mp4 hdr-debout.mov; do verdict "ROUGE sans fournisseur vidéo, $f" "404 -" "$(demander "$f")"; done
fournisseurs PNG JPEG Movie
occ config:system:set preview_ffmpeg_path --value=/usr/local/bin/ffmpeg-absent > /dev/null
apachectl -k graceful > /dev/null 2>&1
sleep 2
for f in h264.mp4 hdr-debout.mov; do verdict "ROUGE sans ffmpeg, $f" "404 -" "$(demander "$f")"; done
occ config:system:set preview_ffmpeg_path --value=/usr/local/bin/ffmpeg > /dev/null
fournisseurs PNG JPEG Movie
verdict "H.264 .mp4" "200 1024x576" "$(demander h264.mp4)"
verdict "vidéo de 2 s" "200 848x480" "$(demander courte.mp4)"
verdict "VP9 .webm" "200 640x360" "$(demander vp9.webm)"
verdict "HEVC 4K HDR .mov, tenue debout, redressée" "200 576x1024" "$(demander hdr-debout.mov)"
verdict "ROUGE fichier illisible" "404 -" "$(demander illisible.mov)"
# Commande native qui prépare une image d'avance : même fournisseur, sans navigateur.
occ preview:cleanup > /dev/null 2>&1
verdict "occ preview:generate" "preview generated" "$(occ preview:generate -s 256x256 "$(cat /tmp/id-h264.mp4)")"
[ "$ko" = 0 ]
