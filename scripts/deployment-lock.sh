# Source after env.sh. Terraform releases its own lock between deploy stages.
deployment_lock_url=https://logos-storage-terraform-state.fra1.digitaloceanspaces.com/devnet/deployment.lock

deployment_lock_request() {
  printf 'user = "%s:%s"\n' "${AWS_ACCESS_KEY_ID:?Missing Spaces state key}" "${AWS_SECRET_ACCESS_KEY:?Missing Spaces state secret}" |
    curl -q -sS -K - --aws-sigv4 aws:amz:fra1:s3 --max-time 30 "$@" "$deployment_lock_url"
}

release_deployment_lock() {
  local owner
  owner=$(deployment_lock_request -f) || return 1
  [[ "$owner" == "$deployment_lock_owner" ]] || return 1
  deployment_lock_request -f -X DELETE || return 1
  trap - EXIT
}

acquire_deployment_lock() {
  local status
  deployment_lock_owner="$(basename "$0") $(date -u +%FT%TZ) $(python3 -c 'import uuid; print(uuid.uuid4())')"
  status=$(deployment_lock_request -X PUT -H 'If-None-Match: *' --data-binary "$deployment_lock_owner" \
    -o /dev/null -w '%{http_code}') || return 1
  case "$status" in
    200|201|204) trap 'release_deployment_lock || echo "Check shared deployment.lock before retrying" >&2' EXIT ;;
    412) echo "Devnet operation already locked by $(deployment_lock_request -f)" >&2; return 1 ;;
    *) echo "Could not acquire devnet lock (HTTP $status)" >&2; return 1 ;;
  esac
}
