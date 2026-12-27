#!/bin/bash
# Sync a pinned upstream Unnidentified/byper release tag into Vendor/byper/.
#
#   ./scripts/sync-byper.sh <tag>
#   BYPER_REPO_DIR=/path/to/byper ./scripts/sync-byper.sh <tag>
#
# Records the upstream tag, commit SHA, and SHA-256 manifest in
# Vendor/byper/UPSTREAM.json.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 <tag>" >&2
  exit 2
fi

TAG="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${ROOT}/Vendor/byper"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ -n "${BYPER_REPO_DIR:-}" ]; then
  REPO="$BYPER_REPO_DIR"
else
  REPO="${TMP}/byper"
  git clone --depth 1 --branch "$TAG" https://github.com/Unnidentified/byper.git "$REPO" >/dev/null
fi

COMMIT="$(git -C "$REPO" rev-parse "${TAG}^{commit}")"
EXTRACT="${TMP}/extract"
mkdir -p "$EXTRACT"
git -C "$REPO" archive "$COMMIT" -- \
  LICENSE \
  tools/json-fields.txt \
  src \
  | tar -x -C "$EXTRACT"

rm -rf "$DEST"
mkdir -p "$DEST/tools" "$DEST/src/app/fonts"

cp "$EXTRACT/LICENSE" "$DEST/LICENSE"
cp "$EXTRACT/tools/json-fields.txt" "$DEST/tools/json-fields.txt"
cp "$EXTRACT"/src/*.c "$DEST/src/"
cp "$EXTRACT"/src/*.h "$DEST/src/"
cp "$EXTRACT"/src/*.m "$DEST/src/"
cp "$EXTRACT/src/app/install_helper.c" "$DEST/src/app/install_helper.c"
cp "$EXTRACT"/src/app/*.swift "$DEST/src/app/"
cp "$EXTRACT"/src/app/fonts/*.ttf "$DEST/src/app/fonts/"

cat > "$DEST/THIRD_PARTY.md" <<'EOF'
# Third-Party Components in Vendor/byper

- byper (`Unnidentified/byper`), MIT License, see `LICENSE`.
- FiraCode font family (`src/app/fonts/FiraCode-*.ttf`) by Nikita Prokopov,
  `https://github.com/tonsky/FiraCode`.
EOF

python3 - "$DEST" "$TAG" "$COMMIT" <<'PY'
import hashlib, json, os, sys

dest, tag, commit = sys.argv[1], sys.argv[2], sys.argv[3]
manifest = {}
for dirpath, _, filenames in os.walk(dest):
    for name in sorted(filenames):
        full = os.path.join(dirpath, name)
        rel = os.path.relpath(full, dest).replace(os.sep, "/")
        if rel == "UPSTREAM.json":
            continue
        h = hashlib.sha256()
        with open(full, "rb") as fh:
            for chunk in iter(lambda: fh.read(65536), b""):
                h.update(chunk)
        manifest[rel] = h.hexdigest()

out = {
    "repo": "Unnidentified/byper",
    "tag": tag,
    "commit": commit,
    "files": dict(sorted(manifest.items())),
}
with open(os.path.join(dest, "UPSTREAM.json"), "w", encoding="utf-8") as fh:
    json.dump(out, fh, indent=2)
    fh.write("\n")
print(f"Synced Unnidentified/byper {tag} ({commit[:12]}), {len(manifest)} files.")
PY
