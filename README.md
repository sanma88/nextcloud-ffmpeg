# nextcloud-ffmpeg

Image officielle `nextcloud:<version>-apache`, plus le `ffmpeg` de Debian, pour que Nextcloud affiche une image d'aperçu sur
les vidéos. Aucun fichier de Nextcloud n'est modifié. Image pour amd64 seulement, à usage privé, sans aucune garantie.

- `Dockerfile` : image de base épinglée par digest, `ffmpeg` épinglé à sa version exacte.
- `ffmpeg-borne.sh` : enveloppe appelée par Nextcloud à la place de `ffmpeg` et `ffprobe` (délai, mémoire, formats). ffmpeg n'atteint
  que son binaire, ses bibliothèques, la vidéo demandée et l'image à produire (Landlock) ; ni réseau, ni signaux, ni droits de fichiers, ni nouveau processus (`filtre.c`).
- `apercus-limite.conf` : 30 s de processeur au plus pour une demande d'aperçu, dans Apache ; le reste du site n'est pas touché.
- `essais/tout.sh` : essais joués avant chaque publication, dont `essais/inventaire.sh`, qui pose de faux secrets et vérifie qu'un
  ffmpeg détourné n'en lit aucun ; `essais/veille.sh` : contrôle hebdomadaire de la version de Debian.

## Réglages de Nextcloud

```
preview_ffmpeg_path      /usr/local/bin/ffmpeg
preview_ffprobe_path     /usr/local/bin/ffprobe
enabledPreviewProviders  ajouter OC\Preview\Movie
```

Faite pour un Nextcloud dont les fichiers sont dans un stockage objet (S3) : ffmpeg n'y lit qu'une copie sous `/tmp`. Avec un
stockage local, l'enveloppe refuse de lire `data/` et aucune image n'est produite.

L'enveloppe demande un noyau avec Landlock. Nextcloud déconseille les aperçus vidéo pour des raisons de sécurité et de
performance : l'enveloppe réduit l'effet d'une faille de `ffmpeg`, elle ne la supprime pas. La limite de `apercus-limite.conf` protège d'un
accident, pas d'une demande fabriquée par un utilisateur malveillant.

## Monter de version

Changer `BASE` ou `FFMPEG_VERSION` dans le `Dockerfile`, puis pousser sur `main`. Utiliser l'image par son digest, affiché au
résumé du travail. Ne pas supprimer du registre un digest encore servi.

```
gh attestation verify oci://ghcr.io/<compte>/nextcloud-ffmpeg@sha256:<digest> --repo <compte>/nextcloud-ffmpeg
```

## Licences

Nextcloud : AGPL-3.0. `ffmpeg` et ses bibliothèques : paquets Debian sous leurs licences (GPL et autres), texte dans
`/usr/share/doc` de l'image, sources sur `https://sources.debian.org` et `https://snapshot.debian.org`.
