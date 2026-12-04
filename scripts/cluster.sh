#!/usr/bin/env bash
set -Eeuo pipefail

action="${1:-}"
shutdown_timeout="${SHUTDOWN_TIMEOUT:-180}"
libvirt_uri="${LIBVIRT_URI:-}"

usage() {
  cat <<USAGE
Usage: $0 <up|down|force-down|status>

Environment:
  LIBVIRT_URI             Override the Libvirt URI from Terraform output
  CONTROL_PLANE_DOMAINS   Optional comma-separated control-plane VM names
  WORKER_DOMAINS          Optional comma-separated worker VM names
  SHUTDOWN_TIMEOUT        Graceful shutdown timeout in seconds (default: 180)
USAGE
}

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

[[ -n "$action" ]] || { usage >&2; exit 2; }
case "$action" in
  up|down|force-down|status) ;;
  -h|--help|help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

command -v virsh >/dev/null 2>&1 || fail "virsh is required. Install the Libvirt client tools first."
command -v terraform >/dev/null 2>&1 || fail "terraform is required to read node names from outputs. Run this in the initialized project directory."
command -v python3 >/dev/null 2>&1 || fail "python3 is required to parse Terraform's JSON outputs."
[[ "$shutdown_timeout" =~ ^[0-9]+$ ]] && (( shutdown_timeout > 0 )) || fail "SHUTDOWN_TIMEOUT must be a positive number of seconds."

read_terraform_output() {
  local output_name="$1"

  terraform output -raw "$output_name" 2>/dev/null || fail "Could not read Terraform output '$output_name'. Run this from the initialized project directory after apply."
}

read_terraform_names() {
  local output_name="$1"

  terraform output -json "$output_name" 2>/dev/null |
    python3 -c 'import json, sys; names = json.load(sys.stdin); sys.stdout.write("\n".join(names)); sys.stdout.write("\n" if names else "")'
}

[[ -n "$libvirt_uri" ]] || libvirt_uri="$(read_terraform_output libvirt_uri)"

declare -a control_plane_domains=()
declare -a worker_domains=()

if [[ -n "${CONTROL_PLANE_DOMAINS:-}" ]]; then
  IFS=',' read -r -a control_plane_domains <<< "$CONTROL_PLANE_DOMAINS"
else
  mapfile -t control_plane_domains < <(read_terraform_names control_plane_names)
fi

if [[ -n "${WORKER_DOMAINS:-}" ]]; then
  IFS=',' read -r -a worker_domains <<< "$WORKER_DOMAINS"
else
  mapfile -t worker_domains < <(read_terraform_names worker_names)
fi

((${#control_plane_domains[@]} > 0)) || fail "No control-plane VM names were found in Terraform output."
for domain in "${control_plane_domains[@]}" "${worker_domains[@]}"; do
  [[ -n "$domain" ]] || fail "A node name is empty. Check the corresponding Terraform output or override."
done

domain_exists() {
  virsh -c "$libvirt_uri" dominfo "$1" >/dev/null 2>&1
}

domain_state() {
  virsh -c "$libvirt_uri" domstate "$1" | awk '{$1=$1; print}'
}

require_domain() {
  local domain="$1"
  domain_exists "$domain" || fail "Libvirt domain '$domain' is not defined. This command only starts or stops existing VMs; it does not provision them."
}

start_domain() {
  local domain="$1"
  local state

  require_domain "$domain"
  state="$(domain_state "$domain")"

  case "$state" in
    running)
      printf 'Already running: %s\n' "$domain"
      ;;
    "shut off")
      printf 'Starting: %s\n' "$domain"
      virsh -c "$libvirt_uri" start "$domain"
      ;;
    paused)
      printf 'Resuming: %s\n' "$domain"
      virsh -c "$libvirt_uri" resume "$domain"
      ;;
    *)
      printf 'Cannot start %s while its state is: %s\n' "$domain" "$state" >&2
      return 1
      ;;
  esac
}

shutdown_domain() {
  local domain="$1"
  local state
  local elapsed=0

  require_domain "$domain"
  state="$(domain_state "$domain")"

  case "$state" in
    "shut off")
      printf 'Already stopped: %s\n' "$domain"
      return 0
      ;;
    running|idle|blocked)
      printf 'Requesting graceful shutdown: %s\n' "$domain"
      virsh -c "$libvirt_uri" shutdown "$domain"
      ;;
    paused)
      printf 'Resuming paused VM before graceful shutdown: %s\n' "$domain"
      virsh -c "$libvirt_uri" resume "$domain"
      virsh -c "$libvirt_uri" shutdown "$domain"
      ;;
    shutdown|"in shutdown")
      printf 'Shutdown already in progress: %s\n' "$domain"
      ;;
    *)
      printf 'Cannot request graceful shutdown for %s in state: %s\n' "$domain" "$state" >&2
      return 1
      ;;
  esac

  while (( elapsed < shutdown_timeout )); do
    state="$(domain_state "$domain")"
    if [[ "$state" == "shut off" ]]; then
      printf 'Stopped: %s\n' "$domain"
      return 0
    fi
    sleep 2
    elapsed=$((elapsed + 2))
  done

  printf 'Timed out waiting for %s to stop after %s seconds. Retry, or use "%s force-down" for an immediate power-off.\n' \
    "$domain" "$shutdown_timeout" "$0" >&2
  return 1
}

force_stop_domain() {
  local domain="$1"
  local state

  require_domain "$domain"
  state="$(domain_state "$domain")"
  if [[ "$state" == "shut off" ]]; then
    printf 'Already stopped: %s\n' "$domain"
    return 0
  fi

  printf 'Forcing power-off (virsh destroy): %s\n' "$domain" >&2
  virsh -c "$libvirt_uri" destroy "$domain"
}

all_domains=("${control_plane_domains[@]}" "${worker_domains[@]}")
case "$action" in
  status)
    for domain in "${all_domains[@]}"; do
      require_domain "$domain"
      printf '%-28s %s\n' "$domain" "$(domain_state "$domain")"
    done
    ;;
  up)
    # Start every control plane before adding workers to the running cluster.
    for domain in "${control_plane_domains[@]}" "${worker_domains[@]}"; do
      start_domain "$domain"
    done
    ;;
  down)
    # Stop workloads first, then control-plane/etcd nodes.
    errors=0
    for domain in "${worker_domains[@]}" "${control_plane_domains[@]}"; do
      shutdown_domain "$domain" || errors=1
    done
    ((errors == 0)) || exit 1
    ;;
  force-down)
    for domain in "${worker_domains[@]}" "${control_plane_domains[@]}"; do
      force_stop_domain "$domain"
    done
    ;;
esac
