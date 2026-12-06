#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$root"
export GHC_ENVIRONMENT=-
unset GHC_PACKAGE_PATH STACK_YAML

compiler=${1:-9.10.3}
if (($# > 1)) || [[ ! $compiler =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  printf 'Usage: %s [GHC_VERSION]\n' "$0" >&2
  exit 2
fi
project="$root/stack.yaml"
package_path=.
if [[ $compiler != 9.10.3 ]]; then
  project="$root/ci/stack/$compiler.yaml"
  package_path=../..
fi
if [[ ! -f $project || ! -f $project.lock ]]; then
  printf 'No locked Stack project for GHC %s\n' "$compiler" >&2
  exit 2
fi

stack_cmd=(stack --system-ghc --no-install-ghc --lock-file error-on-write)
strict=(--ghc-options="-Wall -Wcompat -Werror")
package=ollama-api-0.1.2.0

[[ $(stack --numeric-version) == 3.11.1 ]]
[[ $(cabal --numeric-version) == 3.16.1.0 ]]
[[ $(ghc --numeric-version) == "$compiler" ]]
if ! command -v uconv > /dev/null; then
  printf 'ICU uconv is required to verify Markdown link authorities\n' >&2
  exit 1
fi

# The import policy uses GHC's parser API, independently of the compiler
# whose library, tests and installed package are being verified below.
policy_path=$PATH
if [[ -n ${OLLAMA_VERIFY_POLICY_GHC_BIN:-} ]]; then
  policy_path="$OLLAMA_VERIFY_POLICY_GHC_BIN:$policy_path"
fi
[[ $(PATH="$policy_path" ghc --numeric-version) == 9.10.3 ]]
policy_ghc=$(PATH="$policy_path" command -v ghc)
policy_runghc=$(PATH="$policy_path" command -v runghc)
[[ -x $policy_ghc && -x $policy_runghc ]]
# Run the Haskell release checker with the pinned policy compiler, including
# on the older library compiler matrix. Use the Cabal bundled with this GHC.
check_package=("$policy_runghc" -f "$policy_ghc" -package=Cabal -Wall -Wcompat -Werror "$root/ci/CheckPackage.hs")
PATH="$policy_path" "${check_package[@]}" source "$root"

# Reuse the locked settings in staging and in the external project. Refuse
# files whose packages block is no longer the final two lines.
[[ $(tail -n 2 "$project") == $'packages:\n  - '"$package_path" ]]
project_settings=$(head -n -2 "$project")
supplied_archive=${OLLAMA_VERIFY_SDIST:-}
if [[ -n $supplied_archive ]]; then
  supplied_archive=$(realpath -e -- "$supplied_archive")
fi

work_parent=$(cd -- "${OLLAMA_VERIFY_TMPDIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}" && pwd -P)
work=$(mktemp -d "$work_parent/ollama-api.verify.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work"
printf 'Verification files in %s\n' "$work"
mkdir "$work/staging" "$work/external"

expect_failure() {
  local log=$1 diagnostic=$2
  shift 2
  if "$@" > "$log" 2>&1; then
    printf 'Expected failure containing %s\n' "$diagnostic" >&2
    return 1
  fi
  if ! grep -Fq -- "$diagnostic" "$log"; then
    cat "$log" >&2
    return 1
  fi
}

PATH="$policy_path" "${check_package[@]}" imports ci/import-fixtures/PureLayout.hs
while IFS='|' read -r fixture diagnostic; do
  log="$work/import-$fixture.log"
  if PATH="$policy_path" "${check_package[@]}" imports "ci/import-fixtures/$fixture.hs" > "$log" 2>&1; then
    printf 'Import policy unexpectedly accepted %s\n' "$fixture" >&2
    exit 1
  fi
  if ! grep -Fq -- "$diagnostic" "$log"; then
    cat "$log" >&2
    exit 1
  fi
done <<'IMPORT_FIXTURES'
SameLineClock|import GHC.Clock: module is outside the pure import allowlist
CommentedConcurrent|import Control.Concurrent: module is outside the pure import allowlist
PreludeReadLn|import Prelude: name is outside the pure import allowlist: readLn
HidingPrelude|import Prelude: expected an explicit import list
ExternalWildcard|import Prelude: name is outside the pure import allowlist: Maybe(..)
IMPORT_FIXTURES
printf 'Verified one allowed and five rejected import-policy fixtures\n'

# Fresh Hpack output and sdist are generated using only the package inputs.
cp -R -- LICENSE package.yaml README.md CHANGELOG.md CONTRIBUTING.md SECURITY.md \
  src test examples "$work/staging"
printf '%s\npackages:\n  - .\n' "$project_settings" > "$work/staging/stack.yaml"
cp -- "$project.lock" "$work/staging/stack.yaml.lock"
mkdir "$work/staging/docs"
cp -- docs/native-coverage.md docs/prepared-operations.md docs/public-api-guide.md \
  docs/cookbook.md docs/public-surface-recommendations.md "$work/staging/docs/"
(cd "$work/staging" && "${stack_cmd[@]}" sdist --tar-dir "$work")
cmp -- ollama-api.cabal "$work/staging/ollama-api.cabal"

backslash_source="$work/source\\with-backslash"
cp -R -- "$work/staging" "$backslash_source"
cp -R -- ci "$backslash_source/"
PATH="$policy_path" "${check_package[@]}" source "$backslash_source"
printf 'Verified frozen sources under a path containing a literal backslash\n'

archive="$work/$package.tar.gz"
fresh_extraction="$work/external"
if [[ -n $supplied_archive ]]; then
  fresh_extraction="$work/fresh-sdist"
  mkdir "$fresh_extraction"
fi
"${check_package[@]}" archive "$root" "$archive" "$fresh_extraction"

# Keep the first header's checksum valid while mutating its size field.
gzip -cd -- "$archive" > "$work/fixture.tar"
mkdir "$work/invalid-extraction"
for size in '00000 00000\x00' '00000\x0000000 ' '\x000000000000\x00' '000000000000' '\x800000000000\x00'; do
  printf '%b' "$size" | dd of="$work/fixture.tar" bs=1 seek=124 conv=notrunc status=none
  printf '        ' | dd of="$work/fixture.tar" bs=1 seek=148 conv=notrunc status=none
  checksum=$(od -An -v -tu1 -N512 "$work/fixture.tar" |
    awk '{ for (i = 1; i <= NF; i++) sum += $i } END { print sum }')
  printf '%06o\0 ' "$checksum" |
    dd of="$work/fixture.tar" bs=1 seek=148 conv=notrunc status=none
  gzip -c -- "$work/fixture.tar" > "$work/invalid-size.tar.gz"
  expect_failure "$work/invalid-size.log" "Invalid TAR octal member size" \
    "${check_package[@]}" archive "$root" "$work/invalid-size.tar.gz" "$work/invalid-extraction"
done
[[ -z $(ls -A -- "$work/invalid-extraction") ]]

for change in sibling directory missing changed wrong-type; do
  tree="$work/extracted-$change"
  cp -R -- "$fresh_extraction" "$tree"
  case $change in
    sibling) touch "$tree/extra"; diagnostic='Unexpected extracted archive entry: extra' ;;
    directory)
      mkdir "$tree/$package/docs/extra"
      diagnostic="Unexpected extracted archive entry: $package/docs/extra"
      ;;
    missing) rm "$tree/$package/LICENSE"; diagnostic='Missing extracted archive entries:' ;;
    changed)
      printf '\n' >> "$tree/$package/LICENSE"
      diagnostic='Extracted archive contents differ from verified source: LICENSE'
      ;;
    wrong-type)
      rm "$tree/$package/LICENSE"
      ln -s "$root/LICENSE" "$tree/$package/LICENSE"
      diagnostic="Wrong extracted archive type: $package/LICENSE"
      ;;
  esac
  expect_failure "$work/extracted-$change.log" "$diagnostic" \
    "${check_package[@]}" extracted "$root" "$tree"
done
printf 'Verified malformed TAR size and extracted tree regressions\n'

if [[ -n $supplied_archive ]]; then
  # Validate the private copy that the external build will extract.
  archive="$work/supplied-$package.tar.gz"
  cp -- "$supplied_archive" "$archive"
  "${check_package[@]}" archive "$root" "$archive" "$work/external"
fi
sha256sum -- "$archive"

"${check_package[@]}" doc-links "$work/external/$package"
# Exercise the shipped Markdown verifier against a disposable documentation tree.
cp -R -- "$work/external/$package" "$work/link-fixture"
printf '\n[Unicode](https://bücher.example/guide) [IPv6](https://[::1]/guide) [File](file:///usr/share/doc/)\n' \
  >> "$work/link-fixture/README.md"
"${check_package[@]}" doc-links "$work/link-fixture"
while IFS='|' read -r link diagnostic; do
  cp -- "$work/external/$package/README.md" "$work/link-fixture/README.md"
  printf '\n[Invalid link](%s)\n' "$link" >> "$work/link-fixture/README.md"
  expect_failure "$work/invalid-link.log" "$diagnostic" \
    "${check_package[@]}" doc-links "$work/link-fixture"
done <<'LINK_FIXTURES'
https://[a:b]/guide|Invalid bracketed host
http://|Missing HTTP host
https://|Missing HTTP host
HTTPS:///guide|Missing HTTP host
https://:443/path|Missing HTTP host
https://example／other/guide|Unicode normalization introduces a delimiter
//example℀other/guide|Unicode normalization introduces a delimiter
missing.md|Broken archive link
README.md#missing-heading|Broken archive heading link
LINK_FIXTURES
printf 'Verified external authority and relative Markdown link regressions\n'

"${stack_cmd[@]}" --stack-yaml "$project" test --run-tests --rerun-tests ollama-api "${strict[@]}"

# Use a fresh project and package database. The only library inputs are from the checked sdist.
cd "$work/external"
(cd "$package" && cabal check 2>&1) | tee "$work/cabal-check.log"
[[ $(cat "$work/cabal-check.log") == 'No errors or warnings could be found in the package.' ]]

mkdir consumer probes
cp -- "$root/ci/consumer/Main.hs" consumer/
cp -- "$package/test/DiscoveryChecks.hs" consumer/
cp -- "$root/ci/consumer/consumer.cabal.in" consumer/ollama-api-consumer.cabal
cp -- "$project.lock" stack.yaml.lock
printf '%s\npackages:\n  - %s\n  - consumer\n' "$project_settings" "$package" > stack.yaml
"${stack_cmd[@]}" test --run-tests --rerun-tests ollama-api ollama-api-consumer "${strict[@]}"
"${stack_cmd[@]}" exec ollama-api-consumer

# Compile the shipped source as a downstream module, with only the installed
# package database and no lookup of library source files.
mkdir example-build
"${stack_cmd[@]}" exec ghc -- --make -i -i"$package/examples" -hide-all-packages \
  -Wall -Wcompat -Werror -package base -package aeson -package bytestring -package text -package "$package" \
  -outputdir example-build -o example-build/ollama-offline "$package/examples/Offline.hs"
example-build/ollama-offline all
example-build/ollama-offline stream > "$work/display-stream.log"
[[ $(tail -n 1 "$work/display-stream.log") == 'Hello!' ]]
printf 'Verified all shipped recipes and incremental Chat display against the installed package\n'

# Require GHC to resolve the documented module name from a downstream import.
compile_quickstart() {
  "${stack_cmd[@]}" exec ghc -- --make -fno-code -i -i"$1" -hide-all-packages \
    -Wall -Wcompat -Werror -package base -package bytestring -package text -package "$package" \
    "$root/ci/consumer/ImportQuickstart.hs"
}
mkdir "$work/quickstart" "$work/wrong-quickstart"
guide="$package/docs/public-api-guide.md"
"${check_package[@]}" quickstart "$guide" "$work/quickstart/QuickstartCheck.hs"
cmp -- "$package/examples/QuickstartCheck.hs" "$work/quickstart/QuickstartCheck.hs"
compile_quickstart "$work/quickstart"
sed 's/^module QuickstartCheck /-- module QuickstartCheck\nmodule WrongQuickstart /' "$guide" \
  > "$work/wrong-quickstart.md"
"${check_package[@]}" quickstart "$work/wrong-quickstart.md" "$work/wrong-quickstart/QuickstartCheck.hs"
expect_failure "$work/wrong-quickstart.log" "File name does not match module name" \
  compile_quickstart "$work/wrong-quickstart"
printf 'Verified the downstream quickstart import and rejection of the wrong module name\n'

"${stack_cmd[@]}" haddock ollama-api:lib --no-haddock-deps "${strict[@]}"
doc_root="$package/$("${stack_cmd[@]}" path --dist-dir)/doc/html/ollama-api"
for page in Contracts Framing Operations; do
  test -s "$doc_root/Ollama-Native-$page.html"
done
grep -Fq 'href="Ollama-Native-Contracts.html' "$doc_root/Ollama-Native-Operations.html"
grep -Fq 'href="Ollama-Native-Contracts.html#v:finalMessage"' "$doc_root/Ollama-Native-Operations.html"
grep -Fq 'href="Ollama-Native-Framing.html' "$doc_root/Ollama-Native-Operations.html"
grep -Fq 'href="Ollama-Native-Operations.html' "$doc_root/Ollama-Native-Framing.html"
grep -Fq 'id="v:parseKeepAlive"' "$doc_root/Ollama-Native-Contracts.html"
grep -Fq 'id="v:questionDefinitions"' "$doc_root/Ollama-Native-Contracts.html"
grep -Fq 'is future design.' "$doc_root/Ollama-Native-Operations.html"
printf 'Verified generated Native Haddock pages, facade exports, cross-links and executor boundary\n'

install_root=$("${stack_cmd[@]}" path --local-install-root)
# ghc-pkg uses the locale to decode paths before escaping them for the dump.
LC_ALL=C.UTF-8 "${stack_cmd[@]}" exec ghc-pkg -- --no-user-package-db --expand-pkgroot dump \
  > "$work/registration.txt"
"${check_package[@]}" registration "$work/registration.txt" "$install_root"
awk '!($1 == "name:" && $2 == "ghc-prim")' "$work/registration.txt" > "$work/missing-name.txt"
expect_failure "$work/missing-name.log" "Missing registered package name:" \
  "${check_package[@]}" registration "$work/missing-name.txt" "$install_root"
{ cat "$work/registration.txt"; printf '\n---\n'; cat "$work/registration.txt"; } \
  > "$work/duplicate-id.txt"
expect_failure "$work/duplicate-id.log" "Missing or duplicate GHC package registration ID" \
  "${check_package[@]}" registration "$work/duplicate-id.txt" "$install_root"

# Re-register the real library metadata in a disposable database. Put the
# Unicode component in the containment root so a misdecoded path fails.
local_db=$("${stack_cmd[@]}" path --local-pkg-db)
snapshot_db=$("${stack_cmd[@]}" path --snapshot-pkg-db)
fixture_install="$work/installed bücher"
fixture_db="$fixture_install/pkgdb"
mkdir -p "$fixture_install/import dir"
LC_ALL=C.UTF-8 ghc-pkg init "$fixture_db"
awk '
  /^import-dirs:/ { print "import-dirs: \"${pkgroot}/import dir\""; skip = 1; next }
  skip && /^[[:space:]]/ { next }
  { skip = 0; print }
' "$local_db"/ollama-api-*.conf > "$fixture_db/ollama-api.conf"
LC_ALL=C.UTF-8 ghc-pkg --package-db "$fixture_db" recache
LC_ALL=C.UTF-8 GHC_PACKAGE_PATH="$fixture_db:$snapshot_db:" \
  ghc-pkg --no-user-package-db --expand-pkgroot dump \
  > "$work/quoted-registration.txt"
grep -Fq 'installed b\252cher/import dir"' "$work/quoted-registration.txt"
"${check_package[@]}" registration "$work/quoted-registration.txt" "$fixture_install"
expect_failure "$work/outside-install-root.log" "Library was not installed by the external Stack project" \
  "${check_package[@]}" registration "$work/quoted-registration.txt" "$install_root"
printf 'Verified real ghc-pkg quoted paths and registration rejection cases\n'

reject_legacy_prompt() {
  local fixture=$1 diagnostic=$2 detail=$3 log="probes/$1.log"
  if "${stack_cmd[@]}" exec ghc -- -fno-code -i -hide-all-packages -Wall -Wcompat -Werror \
      -Werror=missing-fields -package base -package "$package" \
      "$root/ci/consumer/$fixture.hs" > "$log" 2>&1; then
    printf 'Legacy prompt fixture unexpectedly compiled: %s\n' "$fixture" >&2
    return 1
  fi
  if ! grep -Eq -- "$diagnostic" "$log" || ! grep -Eq -- "$detail" "$log"; then
    cat "$log" >&2
    return 1
  fi
}

reject_legacy_prompt PromptMissing 'Werror=missing-fields' 'legacyEmbeddingsPrompt ::'
reject_legacy_prompt PromptNull "Couldn't match expected type .*Text" 'with actual type .*Maybe'
printf 'Verified that the packaged consumer rejects omitted and null legacy prompts\n'

reject_import() {
  local module=$1 member=$2 reason=$3 file="probes/${1}${2:+.$2}"
  printf 'module Probe where\nimport %s%s\n' "$module" "${member:+ ($member)}" > "$file.hs"
  if "${stack_cmd[@]}" exec ghc -- -fno-code -i -hide-all-packages \
      -package base -package "$package" "$file.hs" > "$file.log" 2>&1; then
    printf 'Import unexpectedly succeeded: %s %s\n' "$module" "$member" >&2
    return 1
  fi
  if ! grep -Fq -- "$module" "$file.log" || ! grep -Fq -- "$reason" "$file.log"; then
    cat "$file.log" >&2
    return 1
  fi
}

for internal in CheckedJSON ExactJSON JSONEndpoint NativeDecision NativeInference NativeModels; do
  reject_import "Ollama.Internal.$internal" "" "hidden module"
done

for helper in decodeChecked scanNumbers validateDocument valueRemainder; do
  reject_import Ollama.JSON "$helper" "does not export"
done

while read -r module type constructor; do
  reject_import "Ollama.$module" "$type($constructor)" "does not export"
done <<'OPAQUE'
BlobDigest BlobDigest BlobDigest
Delete DeleteRequest DeleteRequest
Embed EmbedRequest EmbedRequest
Endpoint JSONEndpoint JSONEndpoint
Endpoint CloudOrigin CloudOrigin
Image ImageRequest ImageRequest
JSON CheckedObject CheckedObject
Model Model Model
Native CreateConfig CreateConfig
Native.Contracts ChatInput ChatInput
Native.Contracts GenerateInput GenerateInput
Native.Contracts EmbedRequest EmbedRequest
Native.Contracts MediaItem MediaItem
Native.Contracts NativeSystemOneRequest NativeSystemOneRequest
Native.Contracts NonEmptyText NonEmptyText
Native.Framing Framer Framer
Native.Framing PositiveByteCount PositiveByteCount
Native.Operations PreparedSingle PreparedSingle
Native.Operations PreparedStream PreparedStream
Native.Operations PreparedUpload PreparedUpload
Native.Operations RequestHead RequestHead
Reply Reply Reply
SystemOne Questions Questions
SystemOne State State
SystemOne SystemOneKeepAlive Residency
SystemOne SystemOneKeepAlive KeepAliveSeconds
SystemOne Media Media
SystemOne SystemOneRequest SystemOneRequest
Web SearchRequest SearchRequest
Web FetchRequest FetchRequest
OPAQUE

printf 'Verified hidden imports and opaque constructors\n'
printf 'Verified the consumer built and ran from the checked source distribution\n'
