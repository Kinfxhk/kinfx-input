#!/bin/bash
# Rewrite the enabled-input-source plists so KINFX appears at most once.
# Usage: normalize-enabled-sources.sh <bundle-id> <mode-id>
# KINFX_OS_MAJOR overrides `sw_vers` (tests). KINFX_JS_RUNNER=node uses Node
# instead of osascript (tests). The logic lives in normalize-input-sources.js.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <bundle-id> <mode-id>" >&2
  exit 2
fi
ID=$1
MODE=$2

HERE=$(cd "$(dirname "$0")" && pwd)
JS="$HERE/normalize-input-sources.js"
if [[ -n "${KINFX_OS_MAJOR:-}" ]]; then
  OS_MAJOR=$KINFX_OS_MAJOR
else
  OS_MAJOR=$(sw_vers -productVersion | cut -d. -f1)
fi

run_js() {
  if [[ "${KINFX_JS_RUNNER:-}" == node ]]; then
    node "$JS" "$@"
  else
    /usr/bin/osascript -l JavaScript "$JS" "$@"
  fi
}

# macOS /bin/bash is 3.2, where "${empty[@]}" under `set -u` is an error.
# Pass -currentHost as a real word instead of an array that may be empty.
defaults_cmd() {
  local scope=$1
  shift
  if [[ "$scope" == host ]]; then
    defaults -currentHost "$@"
  else
    defaults "$@"
  fi
}

# Read one array. Missing domain or missing key is not an error: the caller
# treats a missing file as "this list does not exist".
read_key() {
  local scope=$1 domain=$2 key=$3 dest=$4
  local plist="$WORK/export-${scope}-${domain}.plist"
  defaults_cmd "$scope" export "$domain" "$plist" || return 1
  plutil -extract "$key" json -o "$dest" "$plist" || return 1
}

apply_plan() {
  local manifest=$1
  [[ -s "$manifest" ]] || return 0
  local scope domain key lines frag
  while IFS=$'\t' read -r scope domain key lines || [[ -n "${scope:-}" ]]; do
    [[ -n "${scope:-}" ]] || continue
    # Replace only this key. The rest of the domain (layouts, selected
    # source, dates) stays in cfprefsd; we never import the whole plist.
    defaults_cmd "$scope" write "$domain" "$key" -array
    if [[ -s "$lines" ]]; then
      while IFS= read -r frag || [[ -n "${frag:-}" ]]; do
        [[ -n "$frag" ]] || continue
        defaults_cmd "$scope" write "$domain" "$key" -array-add "$frag"
      done < "$lines"
    fi
  done < "$manifest"
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/in" "$WORK/plan"

run_js sources-file "$WORK/sources.tsv"
while IFS=$'\t' read -r scope domain key slot || [[ -n "${scope:-}" ]]; do
  [[ -n "${scope:-}" ]] || continue
  dest="$WORK/in/${scope}-${slot}.json"
  if ! read_key "$scope" "$domain" "$key" "$dest"; then
    rm -f "$dest"
  fi
done < "$WORK/sources.tsv"

run_js normalize-dir "$OS_MAJOR" "$ID" "$MODE" "$WORK/in" "$WORK/plan"
apply_plan "$WORK/plan/manifest.tsv"
