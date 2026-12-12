#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$ROOT"

PATTERN='(-----BEGIN (RSA|EC|DSA|OPENSSH|ENCRYPTED PRIVATE|PRIVATE) KEY-----|AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,}|sk-[A-Za-z0-9]{20,}|Bearer[[:space:]]+[A-Za-z0-9._-]{24,})'
if rg --hidden --glob '!.git/**' --glob '!Package.resolved' --glob '!dist/**' -n "$PATTERN" .; then
  echo "Potential secret detected; inspect the matching lines before committing." >&2
  exit 1
fi

echo "Secret scan passed."
