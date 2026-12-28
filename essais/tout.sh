#!/usr/bin/env bash
# Essais de l'image construite, AVANT toute publication : bash essais/tout.sh <image locale>
# Même script sur le runner et sur un poste (DOCKER_DEFAULT_PLATFORM=linux/amd64 si le poste n'est pas amd64).
#   1. image    : versions, enveloppe, aucun fichier de Nextcloud ni paquet de la base modifié, même configuration ;
#   2. vignettes: vrai Nextcloud jetable (SQLite), vidéos fabriquées puis demandées par HTTP, avec les témoins ROUGES
#                 (sans fournisseur vidéo, sans ffmpeg, fichier illisible) ;
#   3. bornes   : confinement et délai, chaque refus vu aussi SANS l'enveloppe (témoin rouge).
#   4. inventaire  : tout ce qu'un ffmpeg détourné atteint à travers l'enveloppe, avec de faux secrets partout ; rien d'attendu
#                 en dehors de la vidéo et de l'image, et un témoin rouge par protection ôtée ;
#   5. limite   : 30 s de processeur pour les demandes d'aperçu, et pour elles seules.
# Deux conteneurs sur un réseau à part, sans port publié, retirés en sortie. Les mots de passe, faux secrets compris, sont tirés au sort et jamais affichés.
set -euo pipefail
IMAGE=${1:?image}
ICI=$(cd "$(dirname "$0")" && pwd)
BASE=$(sh "$ICI/../versions.sh" base)
FFMPEG=$(sh "$ICI/../versions.sh" ffmpeg)
NOM=essai-nextcloud-ffmpeg
# Cache à mot de passe, comme en service : c'est sa connexion que PHP transmettait à ffmpeg.
CACHE=ghcr.io/valkey-io/valkey:8.1.13@sha256:77155c89fcd7fd7a2c129f308630ca0807dc152b913897c7b03e5cfc29197dc0
KO=0

verdict() { # <nom> <attendu> <lu>
    if [ "$2" = "$3" ]; then echo "OK    $1"; else echo "ECHEC $1 : attendu [$2], lu [$3]"; KO=1; fi
}
dans() { docker run --rm --network none --entrypoint sh "$1" -c "$2"; } # <image> <commande>
menage() {
    docker rm -f -v "$NOM" "$NOM-cache" > /dev/null 2>&1 || true
    docker network rm "$NOM" > /dev/null 2>&1 || true
}

echo "--- 1. image"
E=$(sha256sum "$ICI/../ffmpeg-borne.sh" | cut -c1-64)
lu=$(dans "$IMAGE" 'dpkg-query -W -f "\${Version}\n" ffmpeg; for f in ffmpeg ffprobe; do
    sha256sum /usr/local/bin/$f | cut -c1-64; stat -c "%a %U %G" /usr/local/bin/$f; done')
verdict "ffmpeg à la version exacte, enveloppe identique, 0555 root" \
    "$(printf '%s\n' "$FFMPEG" "$E" "555 root root" "$E" "555 root root")" "$lu"
# Nextcloud, PHP, Apache et démarrage : mêmes octets que l'image officielle.
arbre='find /usr/src/nextcloud /entrypoint.sh /cron.sh /upgrade.exclude /usr/local/etc/php /etc/apache2 \
    -type f ! -name apercus-limite.conf -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-64'
verdict "aucun fichier de Nextcloud, de PHP ni d'Apache modifié (un seul ajouté)" "$(dans "$BASE" "$arbre")" "$(dans "$IMAGE" "$arbre")"
paquets='dpkg-query -W -f "\${Package}:\${Architecture}=\${Version}\n" | LC_ALL=C sort'
verdict "aucun paquet de la base retiré ni remplacé" 0 \
    "$(LC_ALL=C comm -23 <(dans "$BASE" "$paquets") <(dans "$IMAGE" "$paquets") | wc -l | tr -d ' ')"
conf='{{json .Config.Env}}{{json .Config.Entrypoint}}{{json .Config.Cmd}}{{json .Config.User}}{{json .Config.WorkingDir}}{{json .Config.Volumes}}{{json .Config.ExposedPorts}}{{json .Config.StopSignal}}'
verdict "même configuration que l'image officielle" "$(docker image inspect "$BASE" --format "$conf")" \
    "$(docker image inspect "$IMAGE" --format "$conf")"
[ "$KO" = 0 ] || { echo ESSAIS_KO; exit 1; }

echo "--- 2. vignettes, dans un vrai Nextcloud"
menage
trap menage EXIT
MDP=FAUXSECRET$(openssl rand -hex 16)
REDIS_HOST_PASSWORD=FAUXSECRET$(openssl rand -hex 16)
export REDIS_HOST_PASSWORD
docker network create "$NOM" > /dev/null
docker run -d --name "$NOM-cache" --network "$NOM" --memory 128m -e REDIS_HOST_PASSWORD --entrypoint sh "$CACHE" \
    -c 'exec valkey-server --save "" --requirepass "$REDIS_HOST_PASSWORD"' > /dev/null
# Capacités et privilèges d'un hébergement durci : l'enveloppe doit marcher dans ces conditions.
MDP="$MDP" docker run -d --name "$NOM" --memory 4g --cpus 2 --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE \
    --cap-add FOWNER --cap-add SETGID --cap-add SETUID --cap-add NET_BIND_SERVICE \
    --security-opt no-new-privileges:true --network "$NOM" -e MDP \
    -e REDIS_HOST="$NOM-cache" -e REDIS_HOST_PASSWORD -e PHP_MEMORY_LIMIT=1G "$IMAGE" > /dev/null
docker cp -q "$ICI" "$NOM:/essais"
docker exec "$NOM" sh /essais/installer.sh
docker exec "$NOM" sh /essais/fabriquer.sh
docker exec "$NOM" sh /essais/vignettes.sh || KO=1

echo "--- 3. confinement"
docker exec -u www-data "$NOM" sh /essais/bornes.sh || KO=1
echo "      noyau $(docker exec "$NOM" uname -r), fs.protected_regular $(docker exec "$NOM" cat /proc/sys/fs/protected_regular)"
docker exec "$NOM" bash /essais/inventaire.sh || KO=1
verdict "aucun processus tué faute de mémoire" 0 \
    "$(docker exec "$NOM" sed -n 's/^oom_kill //p' /sys/fs/cgroup/memory.events)"
echo "--- 5. limite de temps des demandes d'aperçu (environ 3 min)"
docker run --rm --name "$NOM-limite" --network none --cpus 1 -v "$ICI:/essais:ro" --entrypoint bash "$IMAGE" \
    /essais/limite.sh || KO=1
if [ "$KO" = 0 ]; then echo ESSAIS_OK; else echo ESSAIS_KO; exit 1; fi
