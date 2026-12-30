#!/usr/bin/env bash
# Blood C compiler wrapper selecting Clang 19 (required for C23 `#embed` in pkg/ui/linux).
set -euo pipefail
exec clang-19 "$@"
