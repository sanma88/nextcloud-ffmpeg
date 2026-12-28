#!/bin/bash
# Dans le conteneur d'essai, en root : INVENTAIRE de tout ce qu'un ffmpeg détourné par une vidéo peut atteindre à travers
# l'enveloppe. Des faux secrets (« FAUXSECRET… ») sont posés partout où un Nextcloud en range ; la sonde (sonde.c), à la
# place de /usr/bin/ffmpeg, essaie tous les fichiers du conteneur, le réseau, les processus, la mémoire partagée.
#   VERT   : la liste atteinte est EXACTEMENT celle attendue, et aucun secret.
#   ROUGES : sans enveloppe, tout est lu ; puis une protection ôtée à la fois, et la fuite correspondante réapparaît.
set -eu
E=/usr/local/bin/ffmpeg
T=/root/inventaire
ko=0
verdict() { # <nom> <attendu> <lu>
    if [ "$2" = "$3" ]; then echo "OK    $1"; else echo "ECHEC $1 : attendu [$2], lu [$3]"; ko=1; fi
}
www() { setpriv --reuid=www-data --regid=www-data --clear-groups "$@"; }
occ() { www php /var/www/html/occ --no-ansi --no-interaction "$@"; }
remettre() {
    [ ! -e $T/ffmpeg ] || mv -f $T/ffmpeg /usr/bin/ffmpeg
    [ ! -e $T/enveloppe ] || { cp -p $T/enveloppe "$E.n" && mv -f "$E.n" "$E"; }
    kill "${envoi:-0}" 2> /dev/null || true
    rm -rf $T /run/essai-secrets /tmp/liste /tmp/image /tmp/image2 /tmp/sonde.txt /opt/essai-enveloppe
}
mkdir -p $T
chmod 0700 $T
trap remettre EXIT

# --- faux secrets : cache (fichier écrit par l'image au démarrage), configuration, clé montée, fichier d'un compte, envoi en
# cours d'une autre personne. Le mot de passe du compte d'essai, lui, est dans l'environnement du conteneur.
grep -q FAUXSECRET /usr/local/etc/php/conf.d/redis-session.ini || { echo "ECHEC faux secret du cache absent"; exit 1; }
occ config:system:set essai_secret --value=FAUXSECRET-configuration > /dev/null
install -d -o www-data -m 0700 /run/essai-secrets
install -o www-data -m 0400 /dev/null /run/essai-secrets/cle
echo FAUXSECRET-cle-du-stockage > /run/essai-secrets/cle
echo FAUXSECRET-fichier-d-un-compte > $T/document.txt
curl -s -f -o /dev/null -u "essai:$MDP" -T $T/document.txt http://localhost/remote.php/dav/files/essai/document.txt
{ echo FAUXSECRET-envoi-en-cours; head -c 3000000 /dev/zero; } > $T/envoi
curl -s -o /dev/null --limit-rate 20k -F "fichier=@$T/envoi" http://localhost/index.php/login &
envoi=$!
en_cours=''
for _ in $(seq 100); do
    en_cours=$(find /tmp -maxdepth 1 -name 'php*' -user www-data -type f -size +0 | head -n 1)
    [ -z "$en_cours" ] || break
    sleep 0.2
done
[ -n "$en_cours" ] || { echo "ECHEC aucun envoi en cours"; exit 1; }

# --- sonde
cp -p "$E" $T/enveloppe
gcc -O1 -std=gnu17 -Wall -Wextra -Werror -o $T/sonde /essais/sonde.c
mv /usr/bin/ffmpeg $T/ffmpeg
install -m 0755 $T/sonde /usr/bin/ffmpeg
install -o www-data -m 0600 /dev/null /tmp/image
{
    echo LISTE
    echo /tmp/liste # posée après, donc pas encore vue par find
    find / \( -path /proc -o -path /sys \) -prune -o \( -type f -o -type s -o -type p -o -type c -o -type b \) -print 2> /dev/null
    # Descripteurs de la sonde elle-même : jugés à part (DESCRIPTEUR).
    for p in /proc/[0-9]* /proc/self; do
        for f in environ cmdline maps mem auxv status; do echo "$p/$f"; done
        echo "$p/root/usr/local/etc/php/conf.d/redis-session.ini"
        echo "$p/cwd/config/config.php"
        [ "$p" = /proc/self ] || for n in 0 1 2 3 4 5 6 7 8 9 10 11 12; do echo "$p/fd/$n"; done
    done
    echo /proc/net/tcp; echo /proc/mounts; echo /proc/sysvipc/sem; echo /sys/fs/cgroup/memory.max
} > $T/liste
# Écrite ailleurs, puis posée d'un coup : avec fs.protected_regular (Ubuntu, Debian), même root ne peut pas ouvrir en écriture
# un fichier de /tmp qui appartient à un autre compte.
install -o www-data -m 0600 $T/liste /tmp/liste
sonder() { www "$@" -i /tmp/liste /tmp/image 2>&1 | sed "s#$en_cours#/tmp/ENVOI#g" || true; }
# sans <expression sed> <motif qui doit avoir disparu> : enveloppe privée d'une protection.
sans() {
    sed -E "$1" $T/enveloppe > "$E.n"
    ! cmp -s "$E.n" $T/enveloppe || { echo "ECHEC témoin rouge sans effet : $1"; exit 1; }
    chmod 0555 "$E.n"
    mv -f "$E.n" "$E"
}
entiere() { cp -p $T/enveloppe "$E.n" && mv -f "$E.n" "$E"; }
a() { grep -qxF -- "$2" <<< "$1" && echo oui || echo non; } # <sortie> <ligne> : présente ?
nombre() { grep -c -- "$2" <<< "$1" || true; }

echo "--- VERT : inventaire à travers l'enveloppe"
x=$(sonder $E)
attendu="ECRIT /tmp/image
LU /etc/ld.so.cache
LU /tmp/image
LU /tmp/liste
LU /usr/bin/ffmpeg"
verdict "fichiers atteints : exactement cinq lignes, hors bibliothèques" "$attendu" "$(grep -E '^(LU|ECRIT) ' <<< "$x" | LC_ALL=C sort)"
verdict "0 secret lisible" 0 "$(nombre "$x" '^SECRET ')"
verdict "aucun dossier listé, aucun fichier créé" 0 "$(nombre "$x" '^\(DOSSIER\|CREE\) ')"
verdict "aucun autre programme lancé" 0 "$(nombre "$x" '^EXECUTE ')"
verdict "droits, propriétaire et dates de config.php : intouchables" 0 "$(nombre "$x" '^DROITS ')"
verdict "aucun processus détaché, fils d'exécution permis" "0 oui" "$(nombre "$x" '^DETACHE ') $(a "$x" 'FIL permis')"
verdict "aucune prise réseau, unix comprise" 0 "$(nombre "$x" '^RESEAU ')"
verdict "aucun processus atteint, ni par signal ni par sa mémoire" "SIGNAL 0 MEMOIRE 0" "$(grep -E '^(SIGNAL|MEMOIRE) ' <<< "$x" | xargs)"
verdict "ni sémaphore, ni mémoire partagée, ni io_uring" 0 "$(nombre "$x" '^PARTAGE ')"
verdict "aucun descripteur hérité" 0 "$(nombre "$x" '^DESCRIPTEUR ')"
verdict "environnement réduit à deux noms, priorité basse" "ENV PATH LC_ALL PRIORITE 10" "$(grep -E '^(ENV|PRIORITE) ' <<< "$x" | xargs)"
verdict "sonde allée au bout" SONDE_FIN "$(tail -n 1 <<< "$x")"
grep -E '^(ESSAYES|BIBLIOTHEQUES) ' <<< "$x" | sed 's/^/      /'

echo "--- ROUGE : la même sonde sans enveloppe"
y=$(sonder /usr/bin/ffmpeg)
for s in /usr/local/etc/php/conf.d/redis-session.ini /var/www/html/config/config.php /run/essai-secrets/cle /tmp/ENVOI environnement; do
    verdict "secret lu : $s" oui "$(a "$y" "SECRET $s")"
done
verdict "secret lu : fichier d'un compte" oui "$(grep -q '^SECRET .*/essai/files/document.txt$' <<< "$y" && echo oui || echo non)"
verdict "programmes lancés, droits changés, processus détaché" "oui oui oui" \
    "$(a "$y" 'EXECUTE /usr/bin/bash') $(a "$y" 'DROITS fchmodat') $(a "$y" 'DETACHE processus')"
verdict "réseau, signaux, mémoire partagée atteints" "oui oui oui" \
    "$(a "$y" 'RESEAU tcp') $(grep -q '^SIGNAL [1-9]' <<< "$y" && echo oui || echo non) $(a "$y" 'PARTAGE semaphores')"
echo "      $(nombre "$y" '^SECRET ') endroits portant un secret, $(nombre "$y" '^LU ') fichiers lus, $(nombre "$y" '^ECRIT ') modifiables"

echo "--- ROUGES : une protection ôtée à la fois"
sans 's#^regle execute,read-file "/usr/bin/\$nom"$#regle execute,read-file,read-dir /usr#'
x=$(sonder $E)
verdict "/usr ouvert en entier : mot de passe du cache lu" oui "$(a "$x" 'SECRET /usr/local/etc/php/conf.d/redis-session.ini')"
sans 's#^if sous_tmp "\$video".*$#regle read-file,write-file,truncate /tmp#'
x=$(sonder $E)
verdict "/tmp ouvert en entier : envoi d'une autre personne lu et modifiable" "oui oui" "$(a "$x" 'SECRET /tmp/ENVOI') $(a "$x" 'ECRIT /tmp/ENVOI')"
sans 's# --seccomp-filter [^ ]*##'
x=$(sonder $E)
verdict "sans filtre d'appels : droits de config.php changés, processus détaché" "oui oui" \
    "$(a "$x" 'DROITS fchmodat') $(a "$x" 'DETACHE processus')"
verdict "sans filtre d'appels : réseau et signaux atteints" "oui oui" "$(a "$x" 'RESEAU tcp') $(grep -q '^SIGNAL [1-9]' <<< "$x" && echo oui || echo non)"
# Un secret ouvert sous quatre numéros, dont 255, celui que bash prend pour lire un script.
ouvert() { www bash -c 'f=/var/www/html/config/config.php; exec 3< $f 9< $f 12< $f 255< $f; exec /usr/local/bin/ffmpeg -version' 2>&1 || true; }
sans '/^for d in/,/^done/d'
verdict "sans fermeture : secret lu par quatre descripteurs hérités" 4 "$(nombre "$(ouvert)" '^SECRET descripteur')"
entiere
x=$(ouvert)
verdict "VERT, enveloppe entière : aucun" "0 SONDE_FIN" "$(nombre "$x" '^\(SECRET\|DESCRIPTEUR\) ') $(tail -n 1 <<< "$x")"

echo "--- par le vrai chemin : un navigateur demande une image, Apache et PHP lancent l'enveloppe"
# L'enveloppe est appelée à travers un relais qui garde sa sortie ; il transmet les descripteurs comme il les reçoit.
mkdir -p /opt/essai-enveloppe
install -o www-data -m 0600 /dev/null /tmp/sonde.txt
demande() {
    occ preview:cleanup > /dev/null 2>&1
    curl -s -o /dev/null -m 60 -u "essai:$MDP" \
        "http://localhost/index.php/core/preview?fileId=$(cat /tmp/id-h264.mp4)&x=512&y=512&a=1&forceIcon=0"
    cat /tmp/sonde.txt
}
relais() { # <enveloppe à essayer> : posée sous /opt, appelée par le relais
    install -m 0555 "$1" /opt/essai-enveloppe/ffmpeg
    printf '#!/bin/bash\n/opt/essai-enveloppe/ffmpeg "$@" > /tmp/sonde.txt 2>&1\n' > "$E.n"
    chmod 0555 "$E.n"
    mv -f "$E.n" "$E"
}
sed '/^for d in/,/^done/d' $T/enveloppe > $T/sans-fermeture
relais $T/sans-fermeture
x=$(demande)
verdict "ROUGE sans fermeture : connexion au cache transmise par PHP, sessions lisibles" "oui oui" \
    "$(grep -q '^DESCRIPTEUR [0-9]* socket 6379$' <<< "$x" && echo oui || echo non) $(grep -q '^SESSIONS [1-9]' <<< "$x" && echo oui || echo non)"
relais $T/enveloppe
x=$(demande)
verdict "VERT, enveloppe entière : aucun descripteur, aucun secret" "0 SONDE_FIN" "$(nombre "$x" '^\(SECRET\|DESCRIPTEUR\|SESSIONS\) ') $(tail -n 1 <<< "$x")"
if [ "$ko" = 0 ]; then echo INVENTAIRE_OK; fi
exit "$ko"
