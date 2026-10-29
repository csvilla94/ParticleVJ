#!/bin/zsh
# Downloads the AI depth model (M1.8) into Vendor/Models/. It is not committed to git;
# run this once on each machine, then build. The build compiles it into the app bundle.
#
# Model: Depth Anything V2 Small, Core ML F16, from Apple (apple/coreml-depth-anything-v2-small
# on Hugging Face). 49.8 MB, 24.8M parameters, Apache-2.0 license (see NOTICE in Vendor/Models).
# The revision and file hashes are pinned so every machine gets the same model.
set -euo pipefail

REPO="apple/coreml-depth-anything-v2-small"
REVISION="cfef6f6f2a70783dedc0bfae40cecbc2052285d3"
PACKAGE="DepthAnythingV2SmallF16.mlpackage"
ROOT="${0:A:h:h}"
DEST="$ROOT/Vendor/Models"

# path  sha256
FILES=(
  "Manifest.json"                                2883ae290c48fe916dc5ececac03a7d847fa277165a49ef5652fa1d2b9cb55f7
  "Data/com.apple.CoreML/model.mlmodel"          44ac97a3efcfd52113183fb2862ff59cd0368e9ec2e30a90a54980dd11407042
  "Data/com.apple.CoreML/weights/weight.bin"     fa60d9b6a155734f59029ebb882fd54e549bfaee3539c1a9cbd2cbbab64a0fed
)

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for ((i = 1; i <= ${#FILES}; i += 2)); do
  file="${FILES[i]}"
  want="${FILES[i+1]}"
  mkdir -p "$TMP/$PACKAGE/${file:h}"
  echo "Downloading $file"
  curl -fL --retry 3 --progress-bar -o "$TMP/$PACKAGE/$file" \
    "https://huggingface.co/$REPO/resolve/$REVISION/$PACKAGE/$file"
  got="$(shasum -a 256 "$TMP/$PACKAGE/$file" | cut -d' ' -f1)"
  if [[ "$got" != "$want" ]]; then
    echo "Checksum mismatch for $file (got $got)" >&2
    exit 1
  fi
done

mkdir -p "$DEST"
rm -rf "$DEST/$PACKAGE"
mv "$TMP/$PACKAGE" "$DEST/$PACKAGE"
echo "Installed $DEST/$PACKAGE. Build the app to bundle it."
