<?php
// Refait le fichier creux de OC\Preview\Movie::getSparseFile : 10 premiers Mio, trou de zéros, atome « moov » à sa place.
// Usage : php creux.php <source .mov> <sortie>. Exige que la source dépasse 10 Mio, avec son index au-delà.
const TAILLE = 10485760;
[$source, $sortie] = [$argv[1], $argv[2]];
$total = filesize($source);
$f = fopen($source, 'rb');
$position = 0;
$moov = null;
while ($position + 8 < $total) {
	fseek($f, $position);
	$entete = unpack('Ntaille/a4nom', fread($f, 8));
	$taille = $entete['taille'];
	if ($taille === 1) {
		$taille = unpack('J', fread($f, 8))[1];
	} elseif ($taille === 0) {
		$taille = $total - $position;
	}
	if ($entete['nom'] === 'moov') {
		$moov = [$position, $taille];
		break;
	}
	$position += $taille;
}
if ($moov === null || $total <= TAILLE || $moov[0] < TAILLE) {
	fwrite(STDERR, "creux.php : source trop petite, ou index absent ou en tête ($total octets)\n");
	exit(1);
}
$g = fopen($sortie, 'wb');
fseek($f, 0);
stream_copy_to_stream($f, $g, TAILLE);
ftruncate($g, $total);
fseek($f, $moov[0]);
fseek($g, $moov[0]);
stream_copy_to_stream($f, $g, $moov[1]);
