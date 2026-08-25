#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

usage() {
  cat <<'EOF'
Usage: Scripts/swift.sh <format|lint|check>

  format  Format Swift sources in place.
  lint    Check formatting without changing files.
  check   Run lint and the full Swift test suite.
EOF
}

format_sources() {
  swift format format --in-place --recursive "$PROJECT_DIR/Sources" "$PROJECT_DIR/Tests"
}

lint_sources() {
  swift format lint --strict --recursive "$PROJECT_DIR/Sources" "$PROJECT_DIR/Tests"
}

case "${1:-}" in
  format)
    format_sources
    ;;
  lint)
    lint_sources
    ;;
  check)
    lint_sources
    swift test --package-path "$PROJECT_DIR"
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
