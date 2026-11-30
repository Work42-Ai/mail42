#!/usr/bin/env bash
# test-release-plugin.sh — exercises scripts/release-plugin.sh against a throwaway repository (WOR-886).
#
# No keychain, no notarization, no network: `work42` is a stub in a fake Work42.app that writes what `plugin package` writes
# (<plugin>-<version>.zip and release.json), and `security`, `xcrun`, `git push` targets and `gh` are stubs that record every
# call. What it proves is the script's own behaviour: the dry run packages and prints the BuiltInPlugins.json entry without
# tagging, pushing or uploading; --pin edits a work42 checkout's BuiltInPlugins.json and commits nothing; and every way a
# release can be wrong stops before anything is published.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/release-plugin-test.XXXXXX")"
trap 'rm -rf "$ROOT"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "ok    $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }

# The repository: a single-plugin repo shaped like meet42, with origin on GitHub (never fetched in a dry run).
REPO="$ROOT/meet42"
mkdir -p "$REPO/work42-plugin" "$REPO/scripts"
cp "$HERE/release-plugin.sh" "$REPO/scripts/"
printf 'name: meet42\nversion: 2.3.1\nruntime: extension\n' > "$REPO/work42-plugin/plugin.yaml"
printf '0.0.33\n' > "$REPO/.work42-version"
(cd "$REPO" && git init -q -b main && git add -A && git -c user.email=t@t -c user.name=t commit -q -m init \
    && git remote add origin https://github.com/Work42-Ai/meet42.git)

# A Work42.app whose `work42 plugin package <dir> --out <out> ...` writes a zip and its release.json.
APP="$ROOT/Work42.app"
mkdir -p "$APP/Contents/MacOS"
printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>0.0.33</string></dict></plist>' > "$APP/Contents/Info.plist"
cat > "$APP/Contents/MacOS/work42" <<'EOF'
#!/usr/bin/env bash
echo "work42 $*" >> "$CALLS"
[[ "$1 $2" == "plugin package" ]] || exit 64
dir="$3"; shift 3
while [[ $# -gt 0 ]]; do case "$1" in --out) out="$2"; shift 2 ;; *) shift ;; esac; done
name=$(sed -n 's/^name:[[:space:]]*//p' "$dir/plugin.yaml"); version=$(sed -n 's/^version:[[:space:]]*//p' "$dir/plugin.yaml")
mkdir -p "$out"; printf 'zip of %s %s' "$name" "$version" > "$out/$name-$version.zip"
sha=$(shasum -a 256 "$out/$name-$version.zip" | awk '{print $1}')
[[ -z "${FAKE_BAD_SHA:-}" ]] || sha=0000
printf '{"id":"%s","version":"%s","sha256":"%s"}' "${FAKE_ID:-$name}" "$version" "$sha" > "$out/release.json"
EOF
chmod +x "$APP/Contents/MacOS/work42"

# Stubs on PATH: an identity in the keychain, a notary profile, and a gh that records and succeeds.
STUBS="$ROOT/stubs"; mkdir -p "$STUBS"
printf '#!/bin/sh\necho "security $*" >> "$CALLS"\necho "  1) ABC \\"Developer ID Application: Test (74RFQFPVQ9)\\""\n' > "$STUBS/security"
printf '#!/bin/sh\necho "xcrun $*" >> "$CALLS"\nexit 0\n' > "$STUBS/xcrun"
printf '#!/bin/sh\necho "gh $*" >> "$CALLS"\nexit 0\n' > "$STUBS/gh"
chmod +x "$STUBS"/*
export PATH="$STUBS:$PATH" CALLS="$ROOT/calls.log" WORK42_APP="$APP"

# A work42 checkout to pin into.
W42="$ROOT/work42"; mkdir -p "$W42/app"
printf '[\n  {"name": "meet42", "repo": "https://github.com/Work42-Ai/meet42", "tag": "v2.3.1", "plugin_path": "work42-plugin"},\n  {"name": "mail42", "repo": "https://github.com/Work42-Ai/mail42", "tag": "v0.4.5", "plugin_path": "work42-plugin"}\n]\n' > "$W42/app/BuiltInPlugins.json"
cp "$W42/app/BuiltInPlugins.json" "$ROOT/pins.orig"
(cd "$W42" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -q -m init)

run() { : > "$CALLS"; (cd "$REPO" && "$@") > "$ROOT/out.log" 2>&1; STATUS=$?; }
published() { grep -qE '^gh release|^git push' "$CALLS" || [[ -n "$(git -C "$REPO" tag)" ]]; }
URL="https://github.com/Work42-Ai/meet42/releases/download/v2.3.1/meet42-2.3.1.zip"

echo "== 1. --dry-run packages, checks what it wrote, prints the pin, publishes nothing"
run scripts/release-plugin.sh 2.3.1 --dry-run
[[ $STATUS -eq 0 ]] && ok "exit 0" || bad "dry run exit $STATUS: $(tail -3 "$ROOT/out.log")"
[[ -f "$REPO/dist/meet42-2.3.1/meet42-2.3.1.zip" && -f "$REPO/dist/meet42-2.3.1/release.json" && -f "$REPO/dist/meet42-2.3.1/meet42-2.3.1.zip.sha256" ]] \
    && ok "dist/meet42-2.3.1/ has the zip, release.json and the .sha256" || bad "dist contents"
grep -q -- "work42 plugin package work42-plugin --out dist/meet42-2.3.1 --notary-profile work42 --no-notarize" "$CALLS" \
    && ok "plugin package runs with --no-notarize" || bad "package call ($(grep work42 "$CALLS"))"
SHA="$(shasum -a 256 "$REPO/dist/meet42-2.3.1/meet42-2.3.1.zip" | awk '{print $1}')"
grep -qF "{\"name\": \"meet42\", \"version\": \"2.3.1\", \"url\": \"$URL\", \"sha256\": \"$SHA\"}" "$ROOT/out.log" \
    && ok "prints the BuiltInPlugins.json entry with the release url and the zip's SHA-256" || bad "entry ($(grep -A1 'entry' "$ROOT/out.log"))"
grep -q "not published" "$ROOT/out.log" && ok "says it was not published" || bad "not-published note"
! published && ok "no gh call, no push, no tag" || bad "published in a dry run ($(cat "$CALLS"))"
! grep -q "^xcrun" "$CALLS" && ok "no notarytool check without notarization" || bad "xcrun called"

echo "== 2. the default run (notarize) also publishes nothing"
run scripts/release-plugin.sh 2.3.1
[[ $STATUS -eq 0 ]] && ! published && ok "package without --publish: no gh call, no push, no tag" || bad "default run ($STATUS, $(cat "$CALLS"))"
! grep -q -- "--no-notarize" "$CALLS" && grep -q "^xcrun notarytool history --keychain-profile work42" "$CALLS" \
    && ok "it notarizes, after checking the notary profile" || bad "notarize ($(cat "$CALLS"))"

echo "== 3. --check changes nothing"
rm -rf "$REPO/dist"
run scripts/release-plugin.sh 2.3.1 --check
[[ ! -e "$REPO/dist" ]] && ! grep -q "^work42" "$CALLS" && ! published && ok "--check neither packages nor publishes" || bad "--check ($(cat "$CALLS"))"

echo "== 4. --pin writes the entry into a work42 checkout and commits nothing"
run scripts/release-plugin.sh 2.3.1 --dry-run --pin "$W42"
[[ $STATUS -eq 0 ]] && ok "exit 0" || bad "pin exit $STATUS: $(tail -3 "$ROOT/out.log")"
/usr/bin/python3 -I - "$W42/app/BuiltInPlugins.json" "$URL" "$SHA" <<'PY' && ok "meet42 is now the package form, mail42 is unchanged" || bad "pinned file ($(cat "$W42/app/BuiltInPlugins.json"))"
import json, sys
e = json.load(open(sys.argv[1]))
assert e[0] == {"name": "meet42", "version": "2.3.1", "url": sys.argv[2], "sha256": sys.argv[3]}, e[0]
assert e[1] == {"name": "mail42", "repo": "https://github.com/Work42-Ai/mail42", "tag": "v0.4.5", "plugin_path": "work42-plugin"}, e[1]
PY
grep -q '^-  {"name": "meet42", "repo"' "$ROOT/out.log" && grep -q '^+  {"name": "meet42", "version": "2.3.1"' "$ROOT/out.log" \
    && ok "prints the diff" || bad "diff ($(cat "$ROOT/out.log"))"
[[ "$(git -C "$W42" log --oneline | wc -l | tr -d ' ')" == 1 && -n "$(git -C "$W42" status --porcelain)" ]] \
    && ok "the checkout is left modified, not committed" || bad "pin committed"
grep -q "does not exist yet" "$ROOT/out.log" && ok "warns that an unpublished pin must not be committed" || bad "pin warning"
cp "$ROOT/pins.orig" "$W42/app/BuiltInPlugins.json"

echo "== 5. every way a release can be wrong stops before anything is published"
expect_failure() {   # expect_failure <message part> <description> <args...>
    local part="$1" what="$2"; shift 2
    run "$@"
    [[ $STATUS -ne 0 ]] && grep -q -- "$part" "$ROOT/out.log" && ! published && ok "$what" || bad "$what ($STATUS: $(tail -2 "$ROOT/out.log"))"
}
expect_failure "plugin.yaml says version 9.9.9" "a version that is not plugin.yaml's" scripts/release-plugin.sh 9.9.9 --dry-run
expect_failure "--publish needs notarization" "--publish with --dry-run" scripts/release-plugin.sh 2.3.1 --publish --dry-run
expect_failure "clean checkout of main" "--publish from a dirty checkout" bash -c 'touch stray && scripts/release-plugin.sh 2.3.1 --publish'
rm -f "$REPO/stray"
FAKE_ID=other expect_failure "release.json is for 'other'" "release.json for another plugin" scripts/release-plugin.sh 2.3.1 --dry-run
FAKE_BAD_SHA=1 expect_failure "is not the zip's" "release.json whose sha256 is not the zip's" scripts/release-plugin.sh 2.3.1 --dry-run
printf '0.0.32\n' > "$REPO/.work42-version"
expect_failure ".work42-version matches" "a Work42 whose version is not .work42-version" scripts/release-plugin.sh 2.3.1 --dry-run
printf '0.0.33\n' > "$REPO/.work42-version"
expect_failure "no app/BuiltInPlugins.json" "--pin at a folder that is not a work42 checkout" scripts/release-plugin.sh 2.3.1 --dry-run --pin "$ROOT"
expect_failure "drop --pin" "--pin with --check" scripts/release-plugin.sh 2.3.1 --check --pin "$W42"
printf '[{"name": "mail42", "tag": "v0.4.5"}]\n' > "$W42/app/BuiltInPlugins.json"
expect_failure "not a built-in plugin" "--pin of a plugin that is not a built-in" scripts/release-plugin.sh 2.3.1 --dry-run --pin "$W42"
grep -q '"mail42"' "$W42/app/BuiltInPlugins.json" && ! grep -q meet42 "$W42/app/BuiltInPlugins.json" && ok "a refused pin leaves the file as it was" || bad "refused pin changed the file"

echo "PASSED=$pass FAILED=$fail"
[[ "$fail" -eq 0 ]]
