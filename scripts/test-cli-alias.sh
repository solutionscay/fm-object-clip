#!/bin/zsh
# Check the packaged commands with an isolated history.
set -euo pipefail
cd "${0:A:h}/.."
bin=build/FMObjectClip.app/Contents/MacOS
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/history"
echo 'fm-object-clip-cli is now fmclip; the old name will be removed in a later release.' > "$tmp/warning"

check() {
  local expected=$1 current=0 legacy=0
  shift
  "$bin/fmclip" --history "$tmp/history" "$@" > "$tmp/out" 2> "$tmp/err" || current=$?
  "$bin/fm-object-clip-cli" --history "$tmp/history" "$@" > "$tmp/old.out" 2> "$tmp/old.err" || legacy=$?
  [[ $current == $expected && $legacy == $expected ]] || {
    echo "$*: expected exit $expected, got $current and $legacy" >&2
    exit 1
  }
  cmp "$tmp/out" "$tmp/old.out"
  cat "$tmp/warning" "$tmp/err" | cmp - "$tmp/old.err"
  if [[ $expected == 0 ]]; then
    [[ ! -s "$tmp/err" ]]
  fi
  echo "$*: stdout matches, only the alias adds the warning, both exit $expected"
}

check 0 list --json
"$bin/fm-object-clip-cli" --history "$tmp/history" list --json > "$tmp/closed.out" 2>&-
cmp "$tmp/out" "$tmp/closed.out"
echo "list --json with closed stderr: stdout matches, alias exits 0"

check 0 --help
check 2 unknown-command
