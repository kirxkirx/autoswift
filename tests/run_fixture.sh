#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPOSITORY_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
AUTOSWIFT="$REPOSITORY_ROOT/autoswift.sh"
EXPECTED="$SCRIPT_DIR/fixtures/v1674_her/expected_results.json"

for option in --xrt-only --offline --non-interactive --stack --mode --strict; do
    if ! grep -Fq -- "$option" "$AUTOSWIFT"; then
        echo "autoswift.sh does not yet implement the integration-test option $option" >&2
        exit 2
    fi
done

created_workdir=no
if [[ -n "${AUTOSWIFT_WORKDIR:-}" ]]; then
    workdir=$AUTOSWIFT_WORKDIR
else
    workdir=$(mktemp -d "${TMPDIR:-/tmp}/autoswift-integration.XXXXXX")
    created_workdir=yes
fi

cleanup() {
    if [[ "$created_workdir" == yes && "${AUTOSWIFT_KEEP_WORKDIR:-0}" != 1 ]]; then
        rm -rf -- "$workdir"
    else
        echo "Integration workspace retained at $workdir" >&2
    fi
}
trap cleanup EXIT

"$SCRIPT_DIR/stage_fixture.sh" "$workdir" >/dev/null
mkdir -- "$workdir/home"
log="$workdir/autoswift-integration.log"

# Do not read a developer machine's ~/.autoswiftrc. HEASoft and CALDB must be
# initialized by the caller (the integration workflow does this explicitly).
export HOME="$workdir/home"

set +e
(
    cd -- "$workdir"
    "$AUTOSWIFT" \
        --xrt-only \
        --offline \
        --non-interactive \
        --stack no \
        --mode auto \
        --strict
) >"$log" 2>&1
autoswift_status=$?
set -e

if [[ $autoswift_status -ne 0 ]]; then
    echo "autoswift integration run failed with status $autoswift_status" >&2
    tail -n 300 "$log" >&2
    exit "$autoswift_status"
fi

python3 "$SCRIPT_DIR/compare_results.py" \
    "$EXPECTED" \
    "$workdir" \
    --require-complete-baseline \
    | tee -a "$log"
