#!/usr/bin/env bash
# Restore generated controller inputs from the shared deployment without applying.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
source scripts/env.sh
umask 077
mkdir -p artifacts
exec 9>artifacts/deploy.lock
flock -n 9 || { echo 'A local deployment is running' >&2; exit 1; }
terraform -chdir=terraform init -input=false -lockfile=readonly
work=$(mktemp -d artifacts/.prepare.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
terraform -chdir=terraform state pull >"$work/state"
jq -erj '.resources[] | select(.type=="local_file" and .name=="ansible_inventory")
  | .instances[0].attributes.content | select(length>0)' "$work/state" >"$work/inventory.ini"
for name in metadata.json tcp-sprs.json tcp-sprs.txt; do
  obj=$(jq -ce --arg name "$name" '.resources[] | select(.type=="digitalocean_spaces_bucket_object")
    | .instances[].attributes | select((.key | split("/") | last)==$name)' "$work/state")
  url=$(jq -er '"https://\(.bucket).\(.region).digitaloceanspaces.com/\(.key)"' <<<"$obj")
  curl -qfsS --max-time 60 "$url" -o "$work/$name"
  python3 - "$work/$name" "$(jq -er .etag <<<"$obj")" <<'PY'
import hashlib, pathlib, sys
path = pathlib.Path(sys.argv[1])
if hashlib.md5(path.read_bytes()).hexdigest() != sys.argv[2]:
    sys.exit(f'{path.name} differs from Terraform state. Check for a concurrent deployment.')
PY
done
jq -e '{deployment_version: .version, module_url, module_sha256} | select(all(.[]; length>0))' \
  "$work/metadata.json" >"$work/release.json"
mv "$work/inventory.ini" ansible/inventory.ini
mv "$work"/{metadata.json,release.json,tcp-sprs.json,tcp-sprs.txt} artifacts/
echo 'Restored inventory, bootstrap records and deployed release from shared state and Spaces.'
