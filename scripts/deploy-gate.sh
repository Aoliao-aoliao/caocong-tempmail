#!/usr/bin/env bash
# Forced command for the GitHub Actions deploy key (authorized_keys:
#   restrict,command="/usr/local/sbin/nodemail-deploy-gate" ssh-ed25519 ...).
# The key can only do two things:
#   upload <sha>  stdin: tar with nodemail-image.tar.gz + nodemail-image.tar.gz.sha256
#   deploy <sha>  run the server-installed deployment helpers for that release
# Deployment helpers are installed on the server from this repository by the
# owner (see release-tools/README.md); uploaded content is never executed on the
# host, and the image may only carry the tag nodemail:<sha>.
set -euo pipefail
umask 077

ROOT=/opt/nodemail/.deploy
HELPERS=/usr/local/lib/nodemail-deploy
HELPER_FILES=(deploy.sh deploy_preflight.py snapshot_rollback.py cleanup_releases.py site_profile.py)
MAX_UPLOAD_BYTES=$((700 * 1024 * 1024))

fail() { echo "deploy-gate: $1" >&2; exit "${2:-65}"; }

read -r -a request <<< "${SSH_ORIGINAL_COMMAND:-}"
[[ ${#request[@]} -eq 2 ]] || fail 'usage: upload|deploy <40-hex release sha>' 64
action=${request[0]}
sha=${request[1]}
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || fail 'invalid release sha' 64
[[ -f "$ROOT/READY" ]] || fail 'server is not prepared for deployments'
incoming="$ROOT/incoming/$sha"

case "$action" in
  upload)
    mkdir -p "$ROOT/incoming"
    staging=$(mktemp -d "$ROOT/incoming/.upload-$sha.XXXXXX")
    trap 'rm -rf -- "$staging"' EXIT
    head -c "$((MAX_UPLOAD_BYTES + 1))" > "$staging/upload.tar"
    [[ $(stat -c %s "$staging/upload.tar") -le $MAX_UPLOAD_BYTES ]] || fail 'upload too large'
    mkdir "$staging/release"
    tar -x --no-same-owner --no-same-permissions -C "$staging/release" -f "$staging/upload.tar" \
      nodemail-image.tar.gz nodemail-image.tar.gz.sha256 || fail 'unexpected release archive'
    rm -f -- "$staging/upload.tar"
    actual=$(cd "$staging/release" && find . -mindepth 1 -printf '%P %y %n\n' | sort)
    expected=$'nodemail-image.tar.gz f 1\nnodemail-image.tar.gz.sha256 f 1'
    [[ "$actual" = "$expected" ]] || fail 'unexpected release contents'
    [[ "$(cat "$staging/release/nodemail-image.tar.gz.sha256")" =~ ^[0-9a-f]{64}\ \ nodemail-image\.tar\.gz$ ]] || fail 'invalid checksum file'
    (cd "$staging/release" && sha256sum -c --status nodemail-image.tar.gz.sha256) || fail 'image checksum mismatch'
    # docker load would apply every tag in the archive; allow only nodemail:<sha>.
    python3 - "$staging/release/nodemail-image.tar.gz" "nodemail:$sha" <<'PY' || fail 'image archive must contain exactly one image tagged nodemail:<sha>'
import gzip, json, sys, tarfile
with tarfile.open(fileobj=gzip.open(sys.argv[1]), mode='r|') as archive:
    for member in archive:
        if member.name == 'manifest.json':
            manifest = json.load(archive.extractfile(member))
            break
    else:
        raise SystemExit(1)
if len(manifest) != 1 or manifest[0].get('RepoTags') != [sys.argv[2]]:
    raise SystemExit(1)
PY
    rm -rf -- "$incoming"
    mv "$staging/release" "$incoming"
    echo "deploy-gate: release $sha received and verified"
    ;;
  deploy)
    [[ -f "$incoming/nodemail-image.tar.gz" ]] || fail 'release has not been uploaded'
    for file in "${HELPER_FILES[@]}"; do
      [[ -f "$HELPERS/$file" ]] || fail "server helper missing: $file"
      install -m 0700 "$HELPERS/$file" "$incoming/$file"
    done
    exec bash "$incoming/deploy.sh" "$sha"
    ;;
  *)
    fail 'unknown action' 64
    ;;
esac
