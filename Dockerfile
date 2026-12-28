# Image officielle Nextcloud, épinglée par digest, plus le ffmpeg de Debian pour les images d'aperçu des vidéos.
# Forme officielle : nextcloud/docker, README « Adding Features » (FROM + RUN). Aucun fichier de Nextcloud n'est touché.
# ffmpeg est épinglé à sa version exacte : si Debian la retire de son miroir, la construction ÉCHOUE au lieu de changer
# de binaire en silence. Ses dépendances, elles, suivent Debian (la liste est au journal de construction).
ARG BASE=nextcloud:35.0.4-apache@sha256:5595ae2387a168ecb18f68deb26bd6d18da38e10da689a1b229cc74a231a40cc
# Filtre d'appels système, construit à part avec le compilateur de l'image officielle : rien de cette étape ne reste.
FROM ${BASE} AS filtre
COPY filtre.c /filtre.c
RUN gcc -std=c17 -Wall -Wextra -Werror -o /filtre /filtre.c && /filtre > /filtre.bpf && test -s /filtre.bpf

FROM ${BASE}
ARG FFMPEG_VERSION=7:7.1.6-0+deb13u1
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends "ffmpeg=${FFMPEG_VERSION}"; \
    rm -rf /var/lib/apt/lists/*; \
    /usr/bin/ffmpeg -version | grep -q -- --enable-libzimg
# Enveloppe bornée (délai, mémoire, formats, fichiers, réseau) : c'est elle, et elle seule, que Nextcloud doit appeler
# (réglages preview_ffmpeg_path et preview_ffprobe_path).
COPY --chmod=0555 ffmpeg-borne.sh /usr/local/bin/ffmpeg
COPY --chmod=0555 ffmpeg-borne.sh /usr/local/bin/ffprobe
COPY --from=filtre --chmod=0444 /filtre.bpf /usr/local/share/ffmpeg-borne.bpf
# Limite de temps des demandes d'aperçu, dans Apache (seul fichier ajouté à sa configuration).
COPY --chmod=0444 apercus-limite.conf /etc/apache2/conf-enabled/apercus-limite.conf
