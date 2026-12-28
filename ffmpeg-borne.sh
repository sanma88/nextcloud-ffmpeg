#!/bin/bash -p
# Enveloppe de ffmpeg et ffprobe pour les aperçus vidéo de Nextcloud (posée sous /usr/local/bin/ffmpeg et ffprobe,
# le vrai binaire de Debian reste sous /usr/bin). Réglage NATIF côté Nextcloud : preview_ffmpeg_path et
# preview_ffprobe_path. Pourquoi : OC\Preview\Movie lance ffmpeg SANS délai maximal, et reste bloqué si ffmpeg écrit
# plus de 64 Kio d'erreurs (nextcloud/server#67554, non corrigé en 35.0.4).
# Principe : ffmpeg est supposé détourné par la vidéo qu'il lit. Il n'atteint QUE son binaire, ses bibliothèques, la vidéo
# demandée (lecture) et l'image à produire (écriture). essais/inventaire.sh vérifie qu'il n'y a rien d'autre.
#   - fichiers : Landlock, fichier par fichier ; ni /tmp des autres demandes, ni configuration, ni secrets, ni /proc ;
#   - réseau, signaux, mémoire des autres processus : filtre d'appels système (filtre.c) ;
#   - connexions et fichiers ouverts par PHP et Apache : fermés, ffmpeg n'en hérite pas ;
#   - durée : 20 s par appel, puis KILL 2 s après ; mémoire virtuelle, fichier produit et fils d'exécution bornés ;
#   - priorité basse dans le conteneur : les pages passent avant les aperçus ;
#   - formats, codecs et protocoles : liste fermée (téléphones, messageries, appareils photo) ; environnement vidé.
# bash et non sh : dash ne ferme pas un descripteur à deux chiffres. -p : ni BASH_ENV ni fonction héritée. Tout est entre
# accolades : bash a lu le script en entier avant les fermetures.
{
set -eu
PATH=/usr/bin:/bin
nom=${0##*/}
FORMATS=mov,mp4,matroska,webm,avi,mpegts
CODECS=h264,hevc,vp8,vp9,av1,libdav1d,mpeg4,mpeg2video,h263,mjpeg,aac,mp3,mp3float,opus,vorbis,ac3,pcm_s16le
# Nextcloud appelle « ffmpeg … -i <vidéo> … <image> » et « ffprobe … <vidéo> », les deux sous /tmp.
video='' image='' avant=''
for x in "$@"; do
    if [ "$avant" = -i ]; then video=$x; fi
    avant=$x
done
case "$nom" in
    # fatal : jamais 64 Kio d'erreurs. Options placées AVANT -i : elles visent le fichier lu. -t 1 et max_error_rate 1 :
    # Nextcloud ne copie que les 10 premiers Mio d'une vidéo d'un stockage S3 (le reste du fichier est creux) ; sans
    # elles, ffmpeg lit les zéros jusqu'au bout et sort en 69 alors que la vignette est faite (mesuré, HEVC 4K HDR).
    ffmpeg) image=$avant
        set -- -hide_banner -nostdin -loglevel fatal -max_error_rate 1 -threads 2 -t 1 \
        -protocol_whitelist file -format_whitelist "$FORMATS" -codec_whitelist "$CODECS" "$@" ;;
    # la bannière est gardée : Nextcloud y cherche --enable-libzimg pour les vidéos HDR.
    ffprobe) video=$avant
        set -- -protocol_whitelist file -format_whitelist "$FORMATS" -codec_whitelist "$CODECS" "$@" ;;
    *) echo "ffmpeg-borne : nom inattendu" >&2; exit 64 ;;
esac
# Règles Landlock. Un fichier hors de /tmp, ou atteint par un lien, ne reçoit aucune règle : ffmpeg se le voit refuser.
regles=()
regle() { regles+=(--landlock-rule "path-beneath:$1:$2"); }
sous_tmp() { [[ "$1" == /tmp/* && -e "$1" && "$(realpath -e -- "$1")" == "$1" ]]; }
bibliotheques=(/usr/lib/*-linux-gnu)
chargeur=("${bibliotheques[0]}"/ld-linux-*.so.*)
regle execute,read-file "/usr/bin/$nom"
regle execute,read-file "${chargeur[0]}"
regle read-file "${bibliotheques[0]}"
regle read-file /etc/ld.so.cache
if sous_tmp "$video"; then regle read-file "$video"; fi
if sous_tmp "$image" && [ "$image" != "$video" ]; then regle read-file,write-file,truncate "$image"; fi
# Descripteurs : tous fermés au-delà de 2. PHP en transmet (connexion au cache déjà authentifiée), et Landlock ne juge que
# les ouvertures. S'il en reste un, ou si /proc est illisible : refus.
for d in /proc/self/fd/*; do
    n=${d##*/}
    case "$n" in 0 | 1 | 2) continue ;; *[!0-9]*) echo "ffmpeg-borne : descripteurs illisibles" >&2; exit 65 ;; esac
    exec {n}>&-
done
for d in /proc/self/fd/*; do
    case "${d##*/}" in 0 | 1 | 2) continue ;; esac
    # bash rouvre ce script sous un autre numéro quand on le ferme, et le ferme seul à l'exec : reconnu par son fichier.
    if [ -e "$d" ] && ! [ "$d" -ef "$0" ]; then echo "ffmpeg-borne : descripteur ouvert" >&2; exit 65; fi
done
exec env -i PATH=/usr/bin:/bin LC_ALL=C \
    timeout -k 2 20 \
    nice -n 10 \
    prlimit --as=3221225472 --fsize=67108864 --core=0 \
    setpriv --no-new-privs --landlock-access fs "${regles[@]}" --seccomp-filter /usr/local/share/ffmpeg-borne.bpf \
    "/usr/bin/$nom" "$@" < /dev/null
}
