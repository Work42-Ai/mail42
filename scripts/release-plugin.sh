#!/usr/bin/env bash
# release-plugin.sh — package, sign and notarize a Work42 plugin on this Mac, and optionally publish it as a GitHub Release.
#
#   scripts/release-plugin.sh [<plugin>] <version> --check        report readiness only; changes nothing
#   scripts/release-plugin.sh [<plugin>] <version>                build, sign, notarize into dist/<plugin>-<version>/; no upload
#   scripts/release-plugin.sh [<plugin>] <version> --dry-run      the same without notarizing (also --no-notarize): a local
#                                                                 check of the package step, never publishable
#   scripts/release-plugin.sh [<plugin>] <version> --publish      build, sign, notarize, then tag and create the GitHub Release
#   ... --pin <work42 checkout>   also write the package's entry into <checkout>/app/BuiltInPlugins.json and show the diff
#                                 (mail42 and meet42 are Work42's built-ins); it never commits or pushes anything there
#
# Plugins are released from a Mac, never from CI: the Developer ID certificate and the notarization credentials stay in this
# Mac's keychain, and `work42 plugin package` reads an extension plugin's tools from the Work42 running on this Mac (it must have
# this version of the plugin installed and active). `work42 plugin package` does the work: it signs every binary with the
# Developer ID Application identity, builds the extension, notarizes the zip with the `work42` notarytool profile and writes
# <plugin>-<version>.zip and release.json. This script adds the checks before it, the checks of what it wrote, the GitHub
# Release after it (only with --publish: nothing else ever tags, pushes or uploads), and prints the BuiltInPlugins.json entry
# that pins the release: { "name", "version", "url", "sha256" }.
#
# Two repository shapes:
#   a single-plugin repository (mail42, meet42): the plugin is ./work42-plugin, the tag is v<version>.
#   work42-plugins: <plugin> is a folder at the root, the tag is <plugin>-v<version>.
#
# `.work42-version` (one line, e.g. 1.4.2) names the Work42 release whose `work42` CLI packages the plugin. The CLI is read
# from $WORK42_APP (default /Applications/Work42.app); the script refuses an app whose version differs. The release goes to
# this repository's GitHub repo (from the `origin` remote; WORK42_RELEASE_REPO=<owner>/<repo> overrides it).
#
# One-time setup on this Mac (Yan): a Developer ID Application certificate in the login keychain, and
#   xcrun notarytool store-credentials work42 --apple-id <you> --team-id 74RFQFPVQ9
set -euo pipefail

cd "$(dirname "$0")/.."
repo_root="$PWD"

die() { echo "error: $*" >&2; exit 1; }

plugin="" ; version="" ; check_only=false ; publish=false ; notarize=true ; pin_checkout="" ; expect_pin=false
for arg in "$@"; do
  if [[ "$expect_pin" == true ]]; then pin_checkout="$arg"; expect_pin=false; continue; fi
  case "$arg" in
    --check) check_only=true ;;
    --publish) publish=true ;;
    --no-notarize|--dry-run) notarize=false ;;
    --pin) expect_pin=true ;;
    --pin=*) pin_checkout="${arg#--pin=}" ;;
    -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
    -*) die "unknown option $arg" ;;
    *) if [[ -z "$version" && "$arg" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then version="$arg"
       elif [[ -z "$plugin" && -z "$version" ]]; then plugin="$arg"
       else die "unexpected argument $arg"; fi ;;
  esac
done
[[ "$expect_pin" == false ]] || die "--pin needs the path of a work42 checkout"
[[ -n "$version" ]] || die "usage: scripts/release-plugin.sh [<plugin>] <version> [--check|--dry-run|--publish] [--pin <work42 checkout>]"
[[ "$publish" == false || "$notarize" == true ]] || die "--publish needs notarization; drop --dry-run/--no-notarize"
[[ "$check_only" == false || -z "$pin_checkout" ]] || die "--check changes nothing; drop --pin"
if [[ -n "$pin_checkout" ]]; then
  [[ -f "$pin_checkout/app/BuiltInPlugins.json" ]] || die "--pin $pin_checkout: no app/BuiltInPlugins.json there (give a work42 checkout)"
  pin_checkout="$(cd "$pin_checkout" && pwd)"
fi

# Which repository shape is this?
if [[ -f work42-plugin/plugin.yaml ]]; then
  plugin_dir="work42-plugin"
  plugin="$(sed -n 's/^name:[[:space:]]*//p' "$plugin_dir/plugin.yaml" | head -n 1 | tr -d '"'"'"' ')"
  tag="v$version"
else
  [[ -n "$plugin" ]] || die "name the plugin: scripts/release-plugin.sh <plugin> $version"
  plugin_dir="$plugin"
  tag="$plugin-v$version"
fi
[[ -f "$plugin_dir/plugin.yaml" ]] || die "$plugin_dir/plugin.yaml not found"

app="${WORK42_APP:-/Applications/Work42.app}"
cli="$app/Contents/MacOS/work42"
notary_profile="${WORK42_NOTARY_PROFILE:-work42}"
out="dist/$plugin-$version"

# The GitHub repo the release goes to: origin's owner/repo.
github_repo() {
  if [[ -n "${WORK42_RELEASE_REPO:-}" ]]; then echo "$WORK42_RELEASE_REPO"; return; fi
  git remote get-url origin 2>/dev/null | sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\2#p' | sed 's/\.git$//'
}

# ---- readiness checks ---------------------------------------------------------------------------

ready=0 ; blocked=0
check() { # check "<label>" <command…>
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then ready=$((ready + 1)); printf 'READY    %s\n' "$label"
  else blocked=$((blocked + 1)); printf 'BLOCKED  %s\n' "$label"; fi
}

manifest_version() { sed -n 's/^version:[[:space:]]*//p' "$plugin_dir/plugin.yaml" | head -n 1 | tr -d '"'"'"' '; }
version_matches() { [[ "$(manifest_version)" == "$version" ]]; }
has_identity() { security find-identity -v -p codesigning | grep -Fq "Developer ID Application"; }
has_notary_profile() { xcrun notarytool history --keychain-profile "$notary_profile"; }
has_cli() { [[ -x "$cli" ]]; }
cli_version_pinned() {
  [[ -f .work42-version ]] || return 1
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist" 2>/dev/null)" == "$(tr -d '[:space:]' < .work42-version)" ]]
}
knows_repo() { [[ -n "$(github_repo)" ]]; }
clean_main() { [[ "$(git branch --show-current)" == main ]] && [[ -z "$(git status --porcelain)" ]]; }
synced_with_origin() { git fetch --quiet origin main && [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]]; }
tag_free() { [[ -z "$(git ls-remote --tags origin "refs/tags/$tag")" ]]; }
has_gh() { gh auth status; }

readiness_report() {
  printf '%s %s (tag %s) release readiness\n' "$plugin" "$version" "$tag"
  check "$plugin_dir/plugin.yaml says version $version" version_matches
  check "Developer ID Application identity in the login keychain" has_identity
  if [[ "$notarize" == true ]]; then check "notarytool profile '$notary_profile'" has_notary_profile; fi
  check "Work42 CLI at $cli" has_cli
  check ".work42-version matches the app's version (Info.plist; the CLI's own --version is a fixed dev string)" cli_version_pinned
  check "the GitHub repo is known from origin (or WORK42_RELEASE_REPO)" knows_repo
  if [[ "$publish" == true || "$check_only" == true ]]; then
    check "clean checkout of main" clean_main
    check "main is up to date with origin" synced_with_origin
    check "tag $tag does not exist yet" tag_free
    check "GitHub CLI is logged in" has_gh
  fi
  printf '\nSummary: %s ready, %s blocked\n' "$ready" "$blocked"
  [[ "$blocked" -eq 0 ]]
}

if [[ "$check_only" == true ]]; then readiness_report; exit $?; fi
readiness_report || die "not ready — fix the BLOCKED items above, or run --check to see them again"

# ---- package ------------------------------------------------------------------------------------

rm -rf "$out"; mkdir -p "$out"
echo "==> package (sign$([[ "$notarize" == true ]] && echo ', notarize'))"
args=("$plugin_dir" --out "$out" --notary-profile "$notary_profile")
[[ "$notarize" == true ]] || args+=(--no-notarize)
"$cli" plugin package "${args[@]}"

zip="$out/$plugin-$version.zip"
[[ -f "$zip" && -f "$out/release.json" ]] || die "the package step did not write $zip and release.json"

echo "==> checksum"
sha="$(shasum -a 256 "$zip" | awk '{print $1}')"
(cd "$out" && shasum -a 256 "$plugin-$version.zip" | tee "$plugin-$version.zip.sha256")

# What was written is this plugin at this version, and release.json describes this very zip.
field() { plutil -extract "$1" raw -o - "$out/release.json" 2>/dev/null; }
[[ "$(field id)" == "$plugin" ]] || die "release.json is for '$(field id)', not $plugin"
[[ "$(field version)" == "$version" ]] || die "release.json is version $(field version), not $version"
[[ "$(field sha256)" == "$sha" ]] || die "release.json's sha256 $(field sha256) is not the zip's $sha"

repo="$(github_repo)"
url="https://github.com/$repo/releases/download/$tag/$plugin-$version.zip"
entry="$(printf '{"name": "%s", "version": "%s", "url": "%s", "sha256": "%s"}' "$plugin" "$version" "$url" "$sha")"

# ---- publish (only with --publish) --------------------------------------------------------------

if [[ "$publish" == true ]]; then
  echo "==> tag $tag and create the GitHub Release in $repo"
  git tag "$tag"
  git push origin "$tag"
  gh release create "$tag" "$zip" "$out/release.json" "$out/$plugin-$version.zip.sha256" --repo "$repo" --verify-tag \
    --title "$plugin $version" --notes "$plugin $version. Install with: work42 plugin install $url"
  echo "Released $tag."
fi

# ---- the BuiltInPlugins.json entry --------------------------------------------------------------

echo
echo "BuiltInPlugins.json entry for this release:"
echo "  $entry"
if [[ "$publish" != true ]]; then
  echo "(not published: the url does not exist until this version is released with --publish$([[ "$notarize" == true ]] || echo ', which also needs notarization'))"
fi

if [[ -n "$pin_checkout" ]]; then
  pins="$pin_checkout/app/BuiltInPlugins.json"
  before="$(mktemp)"; cp "$pins" "$before"
  /usr/bin/python3 -I - "$pins" "$plugin" "$version" "$url" "$sha" <<'PY' || { rm -f "$before"; die "could not pin $plugin in $pins"; }
import json, sys
path, name, version, url, sha = sys.argv[1:6]
entries = json.load(open(path))
if not any(e.get("name") == name for e in entries):
    sys.exit("%s is not a built-in plugin in %s; only a built-in is pinned there" % (name, path))
entries = [{"name": name, "version": version, "url": url, "sha256": sha} if e.get("name") == name else e for e in entries]
open(path, "w").write("[\n" + ",\n".join("  " + json.dumps(e) for e in entries) + "\n]\n")
PY
  echo
  echo "==> pinned $plugin $version in $pins (not committed; review it, then commit it in that checkout):"
  diff -u "$before" "$pins" | sed '1,2d' || true
  rm -f "$before"
  [[ "$publish" == true ]] || echo "warning: this pin points at a release that does not exist yet; do not commit it before --publish." >&2
fi
