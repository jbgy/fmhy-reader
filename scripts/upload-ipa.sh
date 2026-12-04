#!/usr/bin/env bash
#
# upload-ipa.sh — build the unsigned IPA and share it from catbox in one step
#
# Catbox is the ad-hoc host for handing someone a build without a release; the
# release workflow publishes to GitHub releases instead. The upload is
# re-downloaded and compared byte-for-byte, so a truncated file is caught
# before the link goes out.
#
# Usage:
#   ./scripts/upload-ipa.sh                         # build, then upload
#   ./scripts/upload-ipa.sh --file build/FMHY.ipa   # upload an existing file
#
# Environment overrides (same as build-ipa.sh):
#   VERSION_OVERRIDE=2.2.0  BUILD_NUMBER_OVERRIDE=20200

set -euo pipefail

HOST="https://catbox.moe/user/api.php"

cd "$(dirname "$0")/.."

IPA=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --file)
      IPA="${2:?--file needs a path to an .ipa}"
      shift 2
      ;;
    -h|--help)
      sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$IPA" ]]; then
  ./scripts/build-ipa.sh
  IPA="$(ls -t build/FMHY-*-unsigned.ipa | head -1)"
fi

if [[ ! -f "$IPA" ]]; then
  echo "error: no such file: $IPA" >&2
  exit 1
fi

SIZE="$(wc -c < "$IPA" | tr -d ' ')"
LOCAL_HASH="$(shasum -a 256 "$IPA" | awk '{print $1}')"
echo "==> $(basename "$IPA") ($SIZE bytes)"
echo "    sha256 $LOCAL_HASH"

echo "==> Uploading to catbox"
URL="$(curl -fsS -F "reqtype=fileupload" -F "fileToUpload=@$IPA" "$HOST")"
case "$URL" in
  https://files.catbox.moe/*) ;;
  *)
    echo "error: unexpected upload response: $URL" >&2
    exit 1
    ;;
esac

echo "==> Checking the upload"
TMP="$(mktemp -t fmhy-ipa)"
trap 'rm -f "$TMP"' EXIT
curl -fsS -o "$TMP" "$URL"
REMOTE_HASH="$(shasum -a 256 "$TMP" | awk '{print $1}')"
if [[ "$REMOTE_HASH" != "$LOCAL_HASH" ]]; then
  echo "error: re-download does not match ($REMOTE_HASH)" >&2
  exit 1
fi

echo
echo "✅ $URL"
echo "   $SIZE bytes, sha256 $LOCAL_HASH (re-downloaded and verified)"
