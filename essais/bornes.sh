#!/bin/sh
# Dans le conteneur d'essai, en www-data : limites de l'enveloppe. Chaque refus est d'abord vu SANS elle (témoin rouge),
# sinon il ne prouverait rien.
E=/usr/local/bin
B=/usr/bin
d=$(mktemp -d /tmp/bornes.XXXXXX) || exit 1
trap 'rm -rf "$d"' EXIT
ok=0
ko=0
verdict() { # <nom> <attendu> <lu>
    if [ "$2" = "$3" ]; then ok=$((ok + 1)); echo "OK    $1"; else ko=$((ko + 1)); echo "ECHEC $1 : attendu $2, lu $3"; fi
}
refus() { "$@" 2>&1 | grep -q 'Permission denied' && echo refuse || echo lu; }
image() { [ -s "$d/z.jpg" ] && echo oui || echo non; }

verdict "Landlock présent dans le noyau" oui \
    "$(setpriv --landlock-access fs --landlock-rule path-beneath:execute,read-file,read-dir:/usr /usr/bin/true 2> /dev/null &&
        echo oui || echo non)"
cp /v/courte.mp4 "$d/p.mp4"
: > "$d/z.jpg" # créé d'avance, comme par Nextcloud : l'enveloppe interdit de créer un fichier
$E/ffmpeg -y -ss 1 -i "$d/p.mp4" -f mjpeg -vframes 1 "$d/z.jpg" 2> /dev/null
verdict "vignette dans /tmp" oui "$(image)"

# Vidéo d'iPhone telle que Nextcloud la copie d'un stockage S3 (fichier creux), commande HDR de Movie.php.
VF='zscale=min=2020_ncl:t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p'
cp /v/creux.mov "$d/c.mov"
: > "$d/z.jpg"
debut=$(date +%s)
$E/ffmpeg -y -ss 0 -i "$d/c.mov" -f mjpeg -vframes 1 -vf "$VF" "$d/z.jpg" 2> /dev/null
verdict "HDR 4K en fichier creux : code 0" 0 $?
verdict "HDR 4K en fichier creux : image rendue" oui "$(image)"
echo "      durée $(($(date +%s) - debut)) s"

for f in /var/www/html/config/config.php /var/www/html/version.php /etc/passwd /proc/self/environ; do
    verdict "ROUGE sans enveloppe, lu : $f" lu "$([ -r "$f" ] && refus $B/ffprobe -v error "$f")"
    verdict "illisible par l'enveloppe : $f" refuse "$(refus $E/ffprobe -v error "$f")"
done
ln -s /var/www/html/config/config.php "$d/lien.mp4"
verdict "lien de /tmp vers config.php refusé" refuse "$(refus $E/ffprobe -v error "$d/lien.mp4")"

cible=/var/www/html/data/essai-cible.mp4
cp "$d/p.mp4" "$cible"
avant=$(sha256sum < "$cible")
$E/ffmpeg -y -i "$d/p.mp4" -f mjpeg -vframes 1 "$cible" 2> /dev/null
verdict "écriture hors de /tmp : fichier intact" "$avant" "$(sha256sum < "$cible")"
rm -f "$cible"

mkfifo "$d/bloque.mp4"
debut=$(date +%s)
$E/ffmpeg -y -i "$d/bloque.mp4" -f mjpeg -vframes 1 "$d/z.jpg" 2> /dev/null
rc=$?
duree=$(($(date +%s) - debut))
verdict "fichier qui bloque : coupé" oui "$(case $rc in 124 | 137) echo oui ;; *) echo "non, code $rc" ;; esac)"
verdict "fichier qui bloque : entre 19 et 27 s" oui "$([ $duree -ge 19 ] && [ $duree -le 27 ] && echo oui || echo "non, $duree s")"
timeout -k 2 28 $B/ffmpeg -nostdin -loglevel fatal -y -i "$d/bloque.mp4" -f mjpeg -vframes 1 "$d/z.jpg" 2> /dev/null
verdict "ROUGE sans enveloppe : bloque encore à 28 s, sourd à TERM" 137 $?

$B/ffprobe -v error http://localhost/status.php > /dev/null 2> "$d/r"
verdict "ROUGE sans enveloppe : adresse réseau contactée" non "$(grep -q 'not on whitelist\|Protocol not found' "$d/r" && echo oui || echo non)"
$E/ffprobe -v error http://localhost/status.php > /dev/null 2> "$d/r"
verdict "adresse réseau refusée" oui "$(grep -q 'not on whitelist' "$d/r" && echo oui || echo non)"
printf '#EXTM3U\n#EXTINF:1,\nfile:///var/www/html/config/config.php\n' > "$d/liste.mp4"
$E/ffprobe -v error "$d/liste.mp4" > /dev/null 2>&1
verdict "liste HLS déguisée refusée" oui "$([ $? -ne 0 ] && echo oui || echo non)"
$E/ffmpeg -y -i /v/illisible.mov -f mjpeg -vframes 1 "$d/z.jpg" 2> "$d/erreurs"
verdict "fichier illisible : moins de 64 Kio d'erreurs" oui "$([ "$(stat -c %s "$d/erreurs")" -lt 65536 ] && echo oui || echo non)"
verdict "bannière libzimg gardée (vidéos HDR)" 1 "$($E/ffprobe "$d/p.mp4" 2>&1 | grep -c -- --enable-libzimg)"
echo "BORNES $ok OK, $ko ECHEC"
[ "$ko" = 0 ]
