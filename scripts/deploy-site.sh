#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../site"

case "${1:-}" in
  --preview) target=preview ;;
  --prod) target=production ;;
  *) echo "Usage: bash scripts/deploy-site.sh --preview|--prod [Vercel options]" >&2; exit 2 ;;
esac
shift

artifacts="$(python3 _src/download-artifacts.py)"
exec vercel deploy "$@" --target="$target" --env "PSFR_DOWNLOAD_ARTIFACTS=$artifacts"
