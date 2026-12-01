#!/usr/bin/env bash
# Forced command for the GitHub Actions deploy key (authorized_keys:
#   restrict,command="/usr/local/sbin/nodemail-deploy-gate" ssh-ed25519 ...).
# The key can only run these requests (<sha> = 40-hex release commit):
#   part <sha> <index> <sha256>      stdin: one chunk (<= 32 MiB) of nodemail-image.tar.gz
#   assemble <sha> <count> <sha256>  join chunks 0..count-1 and verify the image archive
#   deploy <sha>                     start the server-installed deployment in the background
#   status <sha>                     report progress; exit 0 done, 1 failed, 75 still running
# The server's network resets long transfers, so the image travels in small
# verified chunks and the deployment never depends on the SSH session staying up.
# Deployment helpers are installed on the server from this repository by the
# owner (see release-tools/README.md); uploaded content is never executed on the
# host, and the image may only carry the tag nodemail:<sha>.
set -euo pipefail
umask 077

ROOT=/opt/nodemail/.deploy
HELPERS=/usr/local/lib/nodemail-deploy
HELPER_FILES=(deploy.sh deploy_preflight.py snapshot_rollback.py cleanup_releases.py site_profile.py)
MAX_PART_BYTES=$((32 * 1024 * 1024))
MAX_PARTS=64

fail() { echo "deploy-gate: $1" >&2; exit "${2:-65}"; }

read -r -a request <<< "${SSH_ORIGINAL_COMMAND:-}"
action=${request[0]:-}
sha=${request[1]:-}
case "$action" in
  part|assemble) [[ ${#request[@]} -eq 4 ]] || fail 'usage: part|assemble <sha> <number> <sha256>' 64 ;;
  deploy|status) [[ ${#request[@]} -eq 2 ]] || fail 'usage: deploy|status <sha>' 64 ;;
  *) fail 'unknown request' 64 ;;
esac
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || fail 'invalid release sha' 64
[[ -f "$ROOT/READY" ]] || fail 'server is not prepared for deployments'
incoming="$ROOT/incoming/$sha"
parts="$ROOT/incoming/.parts-$sha"
log="$ROOT/deploy-$sha.log"
result="$ROOT/deploy-$sha.exit"

if [[ "$action" = part || "$action" = assemble ]]; then
  number=${request[2]}
  digest=${request[3]}
  [[ "$number" =~ ^[0-9]{1,2}$ ]] && ((10#$number < MAX_PARTS + 1)) || fail 'invalid part number' 64
  number=$((10#$number))
  [[ "$digest" =~ ^[0-9a-f]{64}$ ]] || fail 'invalid sha256' 64
fi

case "$action" in
  part)
    ((number < MAX_PARTS)) || fail 'invalid part number' 64
    mkdir -p "$parts"
    name=$(printf 'part-%02d' "$number")
    if [[ -f "$parts/$name" ]] && printf '%s  %s\n' "$digest" "$parts/$name" | sha256sum -c --status; then
      cat > /dev/null
      echo "deploy-gate: $name already received"
      exit 0
    fi
    temporary=$(mktemp "$parts/.$name.XXXXXX")
    trap 'rm -f -- "$temporary"' EXIT
    head -c "$((MAX_PART_BYTES + 1))" > "$temporary"
    [[ $(stat -c %s "$temporary") -le $MAX_PART_BYTES ]] || fail 'part too large'
    printf '%s  %s\n' "$digest" "$temporary" | sha256sum -c --status || fail "$name checksum mismatch"
    mv -- "$temporary" "$parts/$name"
    trap - EXIT
    echo "deploy-gate: $name received"
    ;;
  assemble)
    ((number >= 1)) || fail 'invalid part count' 64
    [[ -d "$parts" ]] || fail 'no parts received'
    staging=$(mktemp -d "$ROOT/incoming/.assemble-$sha.XXXXXX")
    trap 'rm -rf -- "$staging"' EXIT
    for ((index = 0; index < number; index++)); do
      name=$(printf 'part-%02d' "$index")
      [[ -f "$parts/$name" && ! -L "$parts/$name" ]] || fail "missing $name"
      cat -- "$parts/$name"
    done > "$staging/nodemail-image.tar.gz"
    printf '%s  nodemail-image.tar.gz\n' "$digest" > "$staging/nodemail-image.tar.gz.sha256"
    (cd "$staging" && sha256sum -c --status nodemail-image.tar.gz.sha256) || fail 'image checksum mismatch'
    # docker load would apply every tag in the archive; allow only nodemail:<sha>.
    python3 - "$staging/nodemail-image.tar.gz" "nodemail:$sha" <<'PY' || fail 'image archive must contain exactly one image tagged nodemail:<sha>'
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
    mv -- "$staging" "$incoming"
    trap - EXIT
    rm -rf -- "$parts"
    echo "deploy-gate: release $sha assembled and verified"
    ;;
  deploy)
    [[ -f "$incoming/nodemail-image.tar.gz" ]] || fail 'release has not been assembled'
    if [[ -f "$log" && ! -f "$result" ]]; then
      echo "deploy-gate: deployment of $sha already running"
      exit 0
    fi
    for file in "${HELPER_FILES[@]}"; do
      [[ -f "$HELPERS/$file" ]] || fail "server helper missing: $file"
      install -m 0700 "$HELPERS/$file" "$incoming/$file"
    done
    rm -f -- "$result"
    # Keep only the five most recent deployment logs.
    find "$ROOT" -maxdepth 1 -type f -name 'deploy-*.log' -printf '%T@ %p\n' | sort -rn | tail -n +5 \
      | while read -r _ old; do rm -f -- "$old" "${old%.log}.exit"; done
    : > "$log"
    # Detached from this SSH session: a dropped connection must not interrupt it.
    setsid nohup bash -c 'bash "$1/deploy.sh" "$2" >> "$3" 2>&1; echo $? > "$4"' _ \
      "$incoming" "$sha" "$log" "$result" < /dev/null > /dev/null 2>&1 &
    echo "deploy-gate: deployment of $sha started"
    ;;
  status)
    [[ -f "$log" ]] || fail 'no deployment started for this release'
    if [[ ! -f "$result" ]]; then
      echo "deploy-gate: deployment of $sha still running"
      exit 75
    fi
    tail -n 40 -- "$log"
    code=$(cat -- "$result")
    [[ "$code" = 0 ]] || fail "deployment of $sha failed (exit $code)" 1
    echo "deploy-gate: deployment of $sha finished"
    ;;
esac
