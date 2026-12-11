#!/usr/bin/env bash
set -Eeuo pipefail

action="${1:-}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd -- "${script_dir}/.." && pwd)"
compose_dir="${project_root}/ops/haproxy"
compose_file="${compose_dir}/compose.yaml"
config_file="${compose_dir}/haproxy.cfg"

usage() {
  cat <<USAGE
Usage: $0 <provision|render|check|up|down|status|logs>

The render/check/up actions read the active Terraform workspace outputs.
Run Terraform from the intended workspace and apply the HA configuration first.

Environment:
  HAPROXY_IMAGE   Container image override (default: haproxy:3.2-alpine)
USAGE
}

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

[[ -n "$action" ]] || { usage >&2; exit 2; }
case "$action" in
  provision|render|check|up|down|status|logs) ;;
  -h|--help|help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

command -v docker >/dev/null 2>&1 || fail "Docker is required. Install Docker Engine and its Compose plugin for your Linux distribution."
docker compose version >/dev/null 2>&1 || fail "Docker Compose v2 is required (docker compose)."

compose() {
  docker compose --project-directory "$compose_dir" -p "${HAPROXY_PROJECT:-talos-kubernetes-api}" -f "$compose_file" "$@"
}

write_config() {
  local config_content="$1"
  [[ -n "$config_content" ]] || fail "Generated HAProxy configuration is empty."

  local temp_file
  temp_file="$(mktemp "${compose_dir}/.haproxy.cfg.XXXXXX")"
  trap 'rm -f -- "${temp_file:-}"' RETURN
  printf '%s\n' "$config_content" >"$temp_file"
  chmod 0644 "$temp_file"
  mv -f -- "$temp_file" "$config_file"
  trap - RETURN
}

provision_from_environment() {
  command -v python3 >/dev/null 2>&1 || fail "Python 3 is required to decode the generated configuration."
  [[ -n "${HAPROXY_CONFIG_B64:-}" ]] || fail "HAPROXY_CONFIG_B64 is required for the Terraform provisioner."
  local config_content
  config_content="$(python3 -c 'import base64, os; print(base64.b64decode(os.environ["HAPROXY_CONFIG_B64"]).decode(), end="")')" || fail "Could not decode the generated HAProxy configuration."
  write_config "$config_content"
  compose run --rm --no-deps haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg
  compose up -d
}

render_config() {
  command -v terraform >/dev/null 2>&1 || fail "Terraform is required to read the active workspace outputs."
  command -v python3 >/dev/null 2>&1 || fail "Python 3 is required to render the backend server list."

  local enabled bind_address bind_port endpoint balance
  enabled="$(terraform -chdir="$project_root" output -raw haproxy_enabled 2>/dev/null)" || fail "Could not read Terraform output. Initialize and apply the intended HA workspace first."
  [[ "$enabled" == "true" ]] || fail "HAProxy is disabled in this Terraform workspace. Set haproxy_enabled = true and apply first."

  bind_address="$(terraform -chdir="$project_root" output -raw haproxy_bind_address 2>/dev/null)" || fail "Could not read haproxy_bind_address output."
  bind_port="$(terraform -chdir="$project_root" output -raw haproxy_port 2>/dev/null)" || fail "Could not read haproxy_port output."
  endpoint="$(terraform -chdir="$project_root" output -raw cluster_api_endpoint 2>/dev/null)" || fail "Could not read cluster_api_endpoint output."
  balance="$(terraform -chdir="$project_root" output -raw haproxy_balance_algorithm 2>/dev/null)" || fail "Could not read haproxy_balance_algorithm output."

  [[ "$endpoint" == "https://${bind_address}:${bind_port}" ]] || fail "The API endpoint does not match the generated HAProxy listener. Review Terraform outputs before starting HAProxy."
  [[ "$bind_address" =~ ^[0-9.]+$ && "$bind_port" =~ ^[0-9]+$ ]] || fail "The generated bind address or port is invalid."
  [[ "$balance" =~ ^(roundrobin|leastconn|source)$ ]] || fail "Unsupported HAProxy balance algorithm in Terraform output."

  local backends
  backends="$(terraform -chdir="$project_root" output -json control_plane_nodes 2>/dev/null | python3 -c '
import json, sys
data = json.load(sys.stdin)
if isinstance(data, dict) and "value" in data:
    data = data["value"]
if not isinstance(data, dict) or not data:
    raise SystemExit("control_plane_nodes must be a non-empty hostname-to-IP map")
for name, address in sorted(data.items()):
    print(f"  server {name} {address}:6443 check inter 3s fall 3 rise 2")
')" || fail "Could not read control_plane_nodes output."
  [[ -n "$backends" ]] || fail "No Control Plane backends were returned by Terraform."

  local config_content
  config_content="$(cat <<CONFIG
global
  log stdout format raw local0
  maxconn 4096

defaults
  log global
  mode tcp
  option tcplog
  timeout connect 5s
  timeout client 1h
  timeout server 1h
  timeout tunnel 1h

frontend kubernetes_api
  bind ${bind_address}:${bind_port}
  default_backend kubernetes_control_planes

backend kubernetes_control_planes
  balance ${balance}
  option tcp-check
  default-server inter 3s fall 3 rise 2
${backends}
CONFIG
  )"
  write_config "$config_content"
  printf 'Rendered HAProxy configuration: %s\n' "$config_file"
  printf 'Frontend: %s:%s\n' "$bind_address" "$bind_port"
}

case "$action" in
  provision)
    provision_from_environment
    ;;
  render)
    render_config
    ;;
  check)
    render_config
    compose run --rm --no-deps haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg
    ;;
  up)
    render_config
    compose run --rm --no-deps haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg
    compose up -d
    ;;
  down)
    compose down
    ;;
  status)
    compose ps
    ;;
  logs)
    compose logs -f
    ;;
esac
