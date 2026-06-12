#!/usr/bin/env bash
set -euo pipefail

tmp_dir="$(mktemp -d)"
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

cat >"$tmp_dir/docker" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
state_file="${FAKE_DOCKER_STATE:?FAKE_DOCKER_STATE is required}"
cmd="${1:-}"
shift || true

case "$cmd" in
  run)
    echo "fake-timescale-container-id"
    ;;
  rm)
    exit 0
    ;;
  logs)
    echo "fake docker logs: PostgreSQL is still starting"
    ;;
  inspect)
    echo "running"
    ;;
  exec)
    joined=" $* "
    if [[ "$joined" == *"psql"* && "$joined" == *"SELECT"* && "$joined" == *"1"* ]]; then
      count=0
      if [[ -f "$state_file" ]]; then
        count="$(cat "$state_file")"
      fi
      count=$((count + 1))
      echo "$count" >"$state_file"
      if (( count <= 6 )); then
        exit 1
      fi
      exit 0
    fi
    if [[ "$joined" == *"pg_isready"* ]]; then
      exit 0
    fi
    echo "DO"
    ;;
  *)
    echo "unexpected fake docker command: $cmd $*" >&2
    exit 1
    ;;
esac
SH
chmod +x "$tmp_dir/docker"

cat >"$tmp_dir/sleep" <<'SH'
#!/usr/bin/env bash
exit 0
SH
chmod +x "$tmp_dir/sleep"

: >"$tmp_dir/count"
output_file="$tmp_dir/phase1-live-harness-resilience.out"
if ! PATH="$tmp_dir:$PATH" FAKE_DOCKER_STATE="$tmp_dir/count" PHASE1_LIVE_DB_READY_ATTEMPTS=8 bash tests/verify_phase1_tenant_integrity_live.sh >"$output_file" 2>&1; then
  cat "$output_file" >&2
  exit 1
fi

attempts="$(cat "$tmp_dir/count")"
if (( attempts < 7 )); then
  echo "expected live harness to tolerate repeated failed readiness probes before success; attempts=$attempts" >&2
  cat "$output_file" >&2
  exit 1
fi

cat "$output_file"

echo "Phase 1 live harness resilience verification passed"
