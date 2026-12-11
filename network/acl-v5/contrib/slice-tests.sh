#!/usr/bin/env bash
# slice-tests.sh — v5 is rejected and kept as evidence (see ../../acl-consolidated.md).
# The script was byte-identical in v5 and v6, so the single copy lives in acl-v6.
exec "$(dirname "$0")/../../acl-v6/contrib/slice-tests.sh" "$@"
