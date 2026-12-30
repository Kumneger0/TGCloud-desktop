#!/usr/bin/env bash
set -euo pipefail
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
export LD_LIBRARY_PATH="$root/vendor/tdlib/linux-x86_64/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$root/tgcloud" "$@"
