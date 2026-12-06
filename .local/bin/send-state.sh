#!/usr/bin/env bash
# Generate an installed-software inventory and send it over SSH using rsync.
# The remote agent must read inventory.json separately from its own state.json.
# No existing local inventory file is needed. No software is changed.
#
# Requirements: Bash, pacman, Flatpak, jq, rsync, OpenSSH and core utilities.
# Remote: rsync and an existing writable destination directory.
# Configure SSH keys, ports and identities in ~/.ssh/config. Verify the server
# host key through a trusted channel first; unknown/changed keys are refused.
#
# Setup (in this script's directory):
#   cp .env.example .env
#   chmod 600 .env
#   Edit SSH_TARGET and REMOTE_INVENTORY in .env.
#   ./send-state.sh --dry-run
#   ./send-state.sh
#
# .env is trusted Bash code loaded next to the script, regardless of cwd.
# Never commit it or put private values in .env.example. Only the generated
# inventory is sent, not .env, SSH keys or this directory. The inventory itself
# reveals installed software: keep it private and out of Git.
#
# Collection: pacman names/versions, with native/foreign classification;
# Flatpak refs, versions, origins, commits, runtimes and declared permissions.
# Foreign does not necessarily mean AUR. Flatpak permission metadata does not
# include every effective user override. No advisory research is performed.
# A collection failure aborts the send; no incomplete inventory is uploaded.
# The private temporary inventory is removed on exit, including after failure.
# Rsync uses a temporary remote file and atomic rename, mode 600, no --inplace.
# Dry run collects and connects but does not update the remote inventory.
# Do not point REMOTE_INVENTORY at the agent's state.json or evidence files.
# Publish this script and .env.example only; review staged changes for secrets.

set -Eeuo pipefail
STAGE='configuration'
report_error() {
    local code=$? detail=''
    if [[ "$STAGE" == 'rsync/SSH upload' ]]; then
        case "$code" in
            10|12) detail='connection or protocol error' ;;
            11) detail='file I/O error' ;;
            23|24) detail='incomplete transfer; inspect rsync diagnostics' ;;
            30|35) detail='timeout' ;;
            255) detail='SSH connection, authentication or host-key error' ;;
            *) detail='inspect rsync/SSH diagnostics' ;;
        esac
    fi
    printf 'Error: %s failed (exit code %s)%s.\n' "$STAGE" "$code" "${detail:+: $detail}" >&2
    exit "$code"
}
trap report_error ERR
umask 077
export LC_ALL=C
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
BASE_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DRY_RUN=()
case "${1:-}" in
    '') ;;
    --dry-run) DRY_RUN=(--dry-run) ;;
    --help|-h) printf 'Usage: %s [--dry-run]\n' "$0"; exit 0 ;;
    *) fail 'Unknown argument. Use --help.' ;;
esac
[[ $# -le 1 ]] || fail 'Too many arguments.'
for cmd in pacman flatpak jq rsync ssh mktemp; do
    command -v "$cmd" >/dev/null || fail "Required command not found: $cmd"
done
[[ -f "$BASE_DIR/.env" ]] || fail 'Create .env from .env.example first.'
source "$BASE_DIR/.env"
: "${SSH_TARGET:?Set SSH_TARGET in .env}"
: "${REMOTE_INVENTORY:?Set REMOTE_INVENTORY in .env}"
[[ "$SSH_TARGET" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@-]*$ ]] || fail 'Use an SSH alias or user@host.'
[[ "$REMOTE_INVENTORY" = /*/inventory.json ]] || fail 'Remote path must be absolute and end in /inventory.json.'
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT

# One full query plus a native-name list avoids empty foreign-list exit codes.
STAGE='pacman inventory collection'
pacman -Q > "$WORK/packages"
pacman -Qqn > "$WORK/native"
jq -Rn --rawfile native "$WORK/native" '
    ($native | split("\n") | map(select(length > 0))) as $names |
    [inputs | split(" ") | {name: .[0], version: .[1]} |
      . + {source: (if (.name as $n | $names | index($n)) != null
                   then "native" else "foreign" end)}]
' < "$WORK/packages" > "$WORK/pacman.json"
STAGE='Flatpak inventory collection'
# The ref column omits the kind on some Flatpak versions. Query each kind
# explicitly so applications and runtimes with the same ID stay distinct.
for kind in app runtime; do
    flatpak list "--$kind" --columns=ref,version,runtime,origin,installation > "$WORK/flatpak.tsv"
    jq -Rn --arg kind "$kind" '[inputs | split("\t") |
        if length != 5 then error("Unexpected Flatpak columns") else
        {ref: .[0], version: .[1], runtime: .[2], origin: .[3],
         installation: .[4]} end |
        .ref |= (if test("^[^/]+/[^/]+/[^/]+$") then $kind + "/" + . else . end) |
        if (.ref | test("^" + $kind + "/[^/]+/[^/]+/[^/]+$")) then .
        else error("Invalid or mismatched Flatpak ref") end]' \
        < "$WORK/flatpak.tsv" > "$WORK/$kind.json"
done
jq -s 'add' "$WORK/app.json" "$WORK/runtime.json" > "$WORK/flatpak.json"
: > "$WORK/entries.jsonl"
while IFS= read -r entry; do
    ref=$(jq -r '.ref' <<< "$entry")
    installation=$(jq -r '.installation' <<< "$entry")
    case "$installation" in
        user) scope=(--user) ;;
        system) scope=(--system) ;;
        '') fail 'Missing Flatpak installation.' ;;
        *) scope=("--installation=$installation") ;;
    esac
    STAGE="Flatpak installed commit collection ($ref)"
    # Query the installed deployment, not list's abbreviated active column or
    # remote-info, which may describe a newer commit that is not installed.
    commit=$(flatpak info "${scope[@]}" --show-commit "$ref")
    [[ "$commit" =~ ^[0-9a-f]{64}$ ]] || fail "Invalid installed Flatpak commit for $ref (expected 64 lowercase hex characters)."
    STAGE="Flatpak permissions collection ($ref)"
    flatpak info "${scope[@]}" --show-permissions "$ref" > "$WORK/permissions"
    jq --arg commit "$commit" --rawfile permissions "$WORK/permissions" \
        '. + {commit: $commit, declared_permissions: $permissions}' <<< "$entry" >> "$WORK/entries.jsonl"
done < <(jq -c '.[]' "$WORK/flatpak.json")
STAGE='inventory JSON generation'
jq -s '.' "$WORK/entries.jsonl" > "$WORK/flatpak-complete.json"
jq -n --arg generated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --slurpfile pacman "$WORK/pacman.json" \
    --slurpfile flatpak "$WORK/flatpak-complete.json" \
    '{schema_version: 1, kind: "installed-software-inventory",
      generated_at: $generated_at, pacman: $pacman[0], flatpak: $flatpak[0]}' \
    > "$WORK/inventory.json"
STAGE='rsync/SSH upload'
rsync --checksum --perms --chmod=F600 --secluded-args --timeout=60 \
    --rsh='ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=15' \
    "${DRY_RUN[@]}" -- "$WORK/inventory.json" "$SSH_TARGET:$REMOTE_INVENTORY"
if ((${#DRY_RUN[@]})); then
    printf 'Dry run completed; remote inventory was not changed.\n'
else
    printf 'Inventory generated and synchronized successfully.\n'
fi
