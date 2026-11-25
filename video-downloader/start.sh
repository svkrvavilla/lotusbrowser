#!/usr/bin/env bash
cd "$(dirname "${BASH_SOURCE[0]}")"
npx electron . > /tmp/video-downloader.log 2>&1 &
