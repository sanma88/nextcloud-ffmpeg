#!/bin/sh
# Lit les versions épinglées du Dockerfile : seule source, pour le workflow, les essais et la veille.
#   sh versions.sh base | ffmpeg | tag
set -eu
cd "$(dirname "$0")"
base=$(sed -n 's/^ARG BASE=//p' Dockerfile)
ffmpeg=$(sed -n 's/^ARG FFMPEG_VERSION=//p' Dockerfile)
echo "$base" | grep -Eqx 'nextcloud:[0-9]+\.[0-9]+\.[0-9]+-apache@sha256:[0-9a-f]{64}' ||
    { echo "BASE hors forme" >&2; exit 1; }
echo "$ffmpeg" | grep -Eqx '[0-9]+:[0-9]+(\.[0-9]+)+-[0-9a-z.+~]+' || { echo "FFMPEG_VERSION hors forme" >&2; exit 1; }
case "${1:-}" in
    base) echo "$base" ;;
    ffmpeg) echo "$ffmpeg" ;;
    tag) # 35.0.4-apache-ffmpeg7.1.6
        t=${base#nextcloud:}
        v=${ffmpeg#*:}
        echo "${t%@*}-ffmpeg${v%%-*}" ;;
    *) echo "usage : versions.sh base|ffmpeg|tag" >&2; exit 2 ;;
esac
