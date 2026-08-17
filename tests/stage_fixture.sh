#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DATA_DIR="$SCRIPT_DIR/data/v1674_her"
CONTROL_DIR="$SCRIPT_DIR/fixtures/v1674_her"
MANIFEST="$DATA_DIR/SHA256SUMS"

if [[ $# -gt 1 ]]; then
    echo "Usage: $0 [empty-destination]" >&2
    exit 2
fi

if [[ $# -eq 1 ]]; then
    destination=$1
    mkdir -p -- "$destination"
    if [[ -n "$(find "$destination" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
        echo "Refusing to stage into nonempty directory: $destination" >&2
        exit 2
    fi
else
    destination=$(mktemp -d "${TMPDIR:-/tmp}/autoswift-v1674-her.XXXXXX")
fi

if [[ ! -f "$MANIFEST" ]]; then
    echo "Fixture manifest is missing: $MANIFEST" >&2
    exit 2
fi

echo "Verifying committed fixture files" >&2
(
    cd -- "$DATA_DIR"
    sha256sum --check --strict --quiet SHA256SUMS
)

for observation in 00014375003 00014375008 00014375013 00014375019; do
    cp -a -- "$DATA_DIR/$observation" "$destination/"
done
cp -- "$CONTROL_DIR/autoswift_target.conf" "$destination/"
cp -- "$CONTROL_DIR/autoswift_obsid_xrt_answers.txt" "$destination/"

printf '%s\n' "$destination"
