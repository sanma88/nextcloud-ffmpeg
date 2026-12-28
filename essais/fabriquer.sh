#!/bin/sh
# Dans le conteneur d'essai, en root : fabrique les vidéos avec le ffmpeg de Debian (aucun fichier personnel, aucun
# téléchargement). Formes visées : téléphone Android et messagerie (H.264 .mp4), iPhone (HEVC 10 bits HDR .mov, index en
# FIN de fichier, tenu debout), navigateur (VP9 .webm), vidéo de 2 s (plus courte que la première image cherchée, 5 s).
set -eu
mkdir -p /v
cd /v
F="/usr/bin/ffmpeg -nostdin -loglevel error -y"
$F -f lavfi -i testsrc2=s=1280x720:r=30:d=7 -c:v libx264 -preset ultrafast -pix_fmt yuv420p -movflags +faststart h264.mp4
$F -f lavfi -i testsrc2=s=848x480:r=30:d=2 -c:v libx264 -profile:v baseline -pix_fmt yuv420p courte.mp4
$F -f lavfi -i testsrc2=s=640x360:r=15:d=6 -c:v libvpx-vp9 -deadline realtime -cpu-used 8 vp9.webm
$F -f lavfi -i "testsrc2=s=3840x2160:r=30:d=2,noise=alls=18:allf=t" -c:v libx265 -preset ultrafast -b:v 90M \
    -x265-params log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc \
    -tag:v hvc1 -pix_fmt yuv420p10le -color_primaries bt2020 -color_trc arib-std-b67 -colorspace bt2020nc brut.mov
$F -display_rotation:v:0 90 -i brut.mov -c copy hdr-debout.mov
rm -f brut.mov
head -c 3000000 /dev/urandom > illisible.mov
# Forme donnée par Nextcloud quand les fichiers sont dans un stockage S3 : 10 premiers Mio, puis des zéros, puis l'index.
php /essais/creux.php hdr-debout.mov creux.mov
chmod a+r ./*
stat -c 'FABRIQUE %n %s' ./*
