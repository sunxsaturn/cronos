#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST_DIR="$ROOT/manifests"
PACMAN_BIN="${CRONOS_PACMAN:-pacman}"
PACMAN_CONF_BIN="${CRONOS_PACMAN_CONF:-pacman-conf}"
STATUS_FILTER="required"

fail() {
  printf 'PACKAGE SOURCE CHECK FAILED: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'USAGE'
Usage: scripts/check-official-packages.sh [--status required|optional|candidate|conditional|all]

Read-only check against the existing local pacman sync databases. It never
refreshes databases, installs packages, edits pacman.conf, or changes the system.
The default checks only packages marked "required" in manifests/*.tsv.
USAGE
}

while (($#)); do
  case "$1" in
    --status)
      (($# >= 2)) || fail "--status requires a value"
      STATUS_FILTER="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      fail "unknown argument: $1 (try --help)"
      ;;
  esac
done

case "$STATUS_FILTER" in
  required|optional|candidate|conditional|all) ;;
  *) fail "invalid status '$STATUS_FILTER'" ;;
esac

[[ -d "$MANIFEST_DIR" ]] || fail "manifest directory is missing: $MANIFEST_DIR"
command -v "$PACMAN_BIN" >/dev/null 2>&1 || fail "pacman was not found"
command -v "$PACMAN_CONF_BIN" >/dev/null 2>&1 || fail "pacman-conf was not found"

repo_output="$("$PACMAN_CONF_BIN" --repo-list 2>&1)" || fail "could not read enabled pacman repositories: $repo_output"
[[ -n "$repo_output" ]] || fail "pacman has no enabled repositories"

declare -A enabled_repos=()
while IFS= read -r repo; do
  [[ -n "$repo" ]] || continue
  case "$repo" in
    core|extra|multilib) enabled_repos["$repo"]=1 ;;
    *) fail "non-official or unsupported pacman repository is enabled: $repo" ;;
  esac
done <<< "$repo_output"
((${#enabled_repos[@]} > 0)) || fail "no supported official repositories are enabled"

declare -A used_repos=()
declare -A package_source=()
declare -a selected_packages=()
manifest_count=0

shopt -s nullglob
manifests=("$MANIFEST_DIR"/*.tsv)
((${#manifests[@]} > 0)) || fail "no package manifests were found"

for manifest in "${manifests[@]}"; do
  [[ "$(basename -- "$manifest")" != "flatpak.tsv" ]] || continue
  ((manifest_count += 1))
  line_number=0
  while IFS=$'\t' read -r package repository status purpose || [[ -n "${package:-}" ]]; do
    ((line_number += 1))
    [[ -z "${package:-}" || "$package" == \#* || "$package" == package ]] && continue
    [[ "$package" =~ ^[a-z0-9][a-z0-9@._+-]*$ ]] || fail "invalid package name at $manifest:$line_number"
    case "$repository" in core|extra|multilib) ;;
      *) fail "package has a non-official repository label at $manifest:$line_number: $repository" ;;
    esac
    case "$status" in required|optional|candidate|conditional) ;;
      *) fail "invalid status at $manifest:$line_number: $status" ;;
    esac
    [[ -n "${purpose:-}" ]] || fail "missing rationale at $manifest:$line_number"
    [[ -z "${package_source[$package]+x}" ]] || fail "duplicate package declaration: $package"
    package_source["$package"]="$repository"

    if [[ "$STATUS_FILTER" == all || "$STATUS_FILTER" == "$status" ]]; then
      selected_packages+=("$repository/$package")
      used_repos["$repository"]=1
    fi
  done < "$manifest"
done

((${#selected_packages[@]} > 0)) || fail "no packages selected for status '$STATUS_FILTER'"

for repo in "${!used_repos[@]}"; do
  [[ -n "${enabled_repos[$repo]+x}" ]] ||
    fail "required repository '$repo' is disabled; no configuration was changed"
done

cache_dir="$(mktemp -d "${TMPDIR:-/tmp}/cronos-package-check.XXXXXXXX")" || fail "could not create temporary cache"
cleanup() { rm -rf -- "$cache_dir"; }
trap cleanup EXIT

for repo in "${!used_repos[@]}"; do
  if ! "$PACMAN_BIN" -Sl "$repo" >"$cache_dir/$repo.list" 2>"$cache_dir/$repo.err"; then
    details="$(<"$cache_dir/$repo.err")"
    fail "could not read the '$repo' sync database; run a full approved system update first. $details"
  fi
  [[ -s "$cache_dir/$repo.list" ]] ||
    fail "the '$repo' sync database is empty or unavailable; run a full approved system update first"
done

for entry in "${selected_packages[@]}"; do
  repo="${entry%%/*}"
  package="${entry#*/}"
  if ! awk -v wanted="$package" '$2 == wanted { found = 1 } END { exit !found }' "$cache_dir/$repo.list"; then
    fail "declared package '$package' was not found in its required official repository '$repo'"
  fi
  printf 'OK  %s/%s\n' "$repo" "$package"
done

# Resolve the full dependency closure in pacman's print-only mode. This
# uses the existing sync databases and performs no downloads or installation.
if ! "$PACMAN_BIN" --sync --print --print-format '%r/%n' --noconfirm \
  "${selected_packages[@]}" >"$cache_dir/dependency-closure.list" 2>"$cache_dir/dependency-closure.err"; then
  details="$(<"$cache_dir/dependency-closure.err")"
  fail "pacman could not resolve the full dependency closure from the enabled official repositories. $details"
fi
[[ -s "$cache_dir/dependency-closure.list" ]] ||
  fail "pacman returned an empty dependency closure; package sources cannot be verified"

declare -A closure_seen=()
while IFS= read -r entry || [[ -n "$entry" ]]; do
  [[ -n "$entry" ]] || continue
  if [[ ! "$entry" =~ ^([a-z][a-z0-9_-]*)/([a-z0-9][a-z0-9@._+-]*)$ ]]; then
    fail "pacman returned an unrecognized dependency source entry: '$entry'"
  fi
  repo="${BASH_REMATCH[1]}"
  package="${BASH_REMATCH[2]}"
  [[ -n "${enabled_repos[$repo]+x}" ]] ||
    fail "dependency '$package' resolved from an unapproved or disabled repository '$repo'"
  closure_seen["$entry"]=1
done < "$cache_dir/dependency-closure.list"

for entry in "${selected_packages[@]}"; do
  [[ -n "${closure_seen[$entry]+x}" ]] ||
    fail "pacman dependency preview did not include declared package '$entry'; verification is incomplete"
done

for entry in "${!closure_seen[@]}"; do
  printf 'OK  dependency %s\n' "$entry"
done

printf '\nResolved %d direct package entries across %d manifest files and %d unique official packages in the full dependency closure.\n' \
  "${#selected_packages[@]}" "$manifest_count" "${#closure_seen[@]}"
printf 'No package installation, database refresh, repository edit, or system change was performed.\n'
