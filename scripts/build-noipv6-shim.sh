#!/usr/bin/env bash
#
# build-noipv6-shim.sh
#
# This file is part of Gmac, a fork of Whisky.
#
# Gmac is free software: you can redistribute it and/or modify it under the terms
# of the GNU General Public License as published by the Free Software Foundation,
# either version 3 of the License, or (at your option) any later version.
#
# Gmac is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
# without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See the GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License along with Gmac.
# If not, see https://www.gnu.org/licenses/.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SOURCE="$SCRIPT_DIR/gmac_noipv6.c"
OUTPUT="${1:-$REPO_ROOT/build/noipv6-shim/libgmac-noipv6.dylib}"

mkdir -p "$(dirname "$OUTPUT")"

clang -arch x86_64 -arch arm64 -shared -O2 -Wall -Wextra -Werror \
  -mmacosx-version-min=12.0 \
  -install_name @rpath/libgmac-noipv6.dylib \
  -lresolv \
  "$SOURCE" -o "$OUTPUT"

codesign --force --sign - "$OUTPUT"
echo "Built universal IPv6 shim: $OUTPUT"
