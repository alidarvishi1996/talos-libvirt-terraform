#!/usr/bin/env bash
set -Eeuo pipefail

action="${1:-}"
shutdown_timeout="${SHUTDOWN_TIMEOUT:-180}"
libvirt_uri="${LIBVIRT_URI:-}"
control_plane_domain="${CONTROL_PLANE_DOMAIN:-}"
worker_domain="${WORKER_DOMAIN:-}"

usage() {
  cat <<USAGE
Usage: $0 <up|down|force-down|status>

Environment:
  CONTROL_PLANE_DOMAIN  Override the control-plane domain name from Terraform output
  WORKER_DOMAIN         Override the worker domain name from Terraform output
  LIBVIRT_URI           Override the Libvirt URI from Terraform output
  SHUTDOWN_TIMEOUT   Graceful shutdown timeout in seconds (default: 180)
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
[[ "$shutdown_timeout" =~ ^[0-9]+$ ]] && (( shutdown_timeout > 0 )) || fail "SHUTDOWN_TIMEOUT must be a positive number of seconds."

read_terraform_output() {
  local output_name="$1"

  command -v terraform >/dev/null 2>&1 || fail "terraform is required to read '$output_name'. Run this from the initialized project directory."
  terraform output -raw "$output_name" 2>/dev/null || fail "Could not read Terraform output '$output_name'. Run this from the initialized project directory after apply."
}

[[ -n "$libvirt_uri" ]] || libvirt_uri="$(read_terraform_output libvirt_uri)"
[[ -n "$control_plane_domain" ]] || control_plane_domain="$(read_terraform_output control_plane_name)"
[[ -n "$worker_domain" ]] || worker_domain="$(read_terraform_output worker_name)"

domains=("$control_plane_domain" "$worker_domain")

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

case "$action" in
  status)
    for domain in "${domains[@]}"; do
      require_domain "$domain"
      printf '%-28s %s\n' "$domain" "$(domain_state "$domain")"
    done
    ;;
  up)
    # Bring up the control plane before the worker.
    for domain in "${domains[@]}"; do
      start_domain "$domain"
    done
    ;;
  down)
    # Stop workloads first, then the control plane/etcd node.
    errors=0
    for domain in "$worker_domain" "$control_plane_domain"; do
      shutdown_domain "$domain" || errors=1
    done
    if (( errors > 0 )); then
      exit 1
    fi
    ;;
  force-down)
    # The worker is stopped before the control plane; disks and definitions remain.
    for domain in "$worker_domain" "$control_plane_domain"; do
      force_stop_domain "$domain"
    done
    ;;
esac
