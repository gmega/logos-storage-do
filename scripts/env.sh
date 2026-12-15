#!/usr/bin/env bash
# Source this file before running terraform/ansible:  source scripts/env.sh
#
# Exports the credentials the tooling reads from the environment:
#   - DIGITALOCEAN_ACCESS_TOKEN : Droplets, firewall, SSH keys (from $DO_TOKEN)
#   - SPACES_ACCESS_KEY_ID      : Spaces bucket + objects (from scripts/.spaces.env)
#   - SPACES_SECRET_ACCESS_KEY

export DIGITALOCEAN_ACCESS_TOKEN="${DIGITALOCEAN_ACCESS_TOKEN:-${DO_TOKEN:-}}"

_env_here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
if [[ -z "${SPACES_ACCESS_KEY_ID:-}" && -z "${SPACES_SECRET_ACCESS_KEY:-}" && -f "${_env_here}/.spaces.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "${_env_here}/.spaces.env"
  set +a
fi
unset _env_here

if [[ -z "${DIGITALOCEAN_ACCESS_TOKEN}" ]]; then
  echo "WARNING: DIGITALOCEAN_ACCESS_TOKEN/DO_TOKEN is not set." >&2
fi

# Terraform's S3 backend uses AWS variables independently of the DO provider.
# Source in a subshell to keep the Spaces credentials local to devnet work.
if [[ -n "${STATE_ACCESS_KEY_ID:-}" || -n "${STATE_SECRET_ACCESS_KEY:-}" ]]; then
  export AWS_ACCESS_KEY_ID="${STATE_ACCESS_KEY_ID:?Missing state access key}"
  export AWS_SECRET_ACCESS_KEY="${STATE_SECRET_ACCESS_KEY:?Missing state secret}"
elif [[ -n "${SPACES_ACCESS_KEY_ID:-}" && -n "${SPACES_SECRET_ACCESS_KEY:-}" ]]; then
  export AWS_ACCESS_KEY_ID="$SPACES_ACCESS_KEY_ID"
  export AWS_SECRET_ACCESS_KEY="$SPACES_SECRET_ACCESS_KEY"
else
  echo "Set Spaces or dedicated state credentials before using the devnet backend." >&2
  return 1
fi
unset AWS_SESSION_TOKEN AWS_SECURITY_TOKEN AWS_PROFILE
