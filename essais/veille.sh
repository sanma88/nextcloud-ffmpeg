#!/bin/sh
# Debian propose-t-il une version de ffmpeg plus récente que celle de l'image ? Code 1 si oui (ou si la version épinglée a
# disparu du miroir) : c'est le signal de reconstruire. Lecture seule, dans l'image officielle.
set -eu
ici=$(cd "$(dirname "$0")/.." && pwd)
epinglee=$(sh "$ici/versions.sh" ffmpeg)
base=$(sh "$ici/versions.sh" base)
lue=$(docker run --rm --entrypoint sh "$base" -c \
    'apt-get update -qq > /dev/null && apt-cache policy ffmpeg' | sed -n 's/^ *Candidate: //p')
[ -n "$lue" ] || { echo "VEILLE_KO version de Debian illisible"; exit 1; }
if [ "$lue" = "$epinglee" ]; then
    echo "VEILLE_OK ffmpeg $lue"
else
    echo "VEILLE_RECONSTRUIRE Debian propose $lue, l'image a $epinglee : changer FFMPEG_VERSION dans le Dockerfile"
    exit 1
fi
