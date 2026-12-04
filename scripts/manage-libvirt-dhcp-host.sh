#!/usr/bin/env bash
set -euo pipefail

action="${1:?Usage: manage-libvirt-dhcp-host.sh ensure|remove}"
libvirt_uri="${LIBVIRT_URI:?LIBVIRT_URI is required}"
network="${LIBVIRT_NETWORK:?LIBVIRT_NETWORK is required}"
mac="${WORKER_MAC:?WORKER_MAC is required}"
ip="${WORKER_IP:?WORKER_IP is required}"
name="${WORKER_NAME:?WORKER_NAME is required}"

if [[ "$action" != "ensure" && "$action" != "remove" ]]; then
  printf 'Unsupported action: %s\n' "$action" >&2
  exit 2
fi

if ! virsh -c "$libvirt_uri" net-info "$network" >/dev/null 2>&1; then
  if [[ "$action" == "remove" ]]; then
    exit 0
  fi

  printf 'Libvirt network %s is not defined.\n' "$network" >&2
  exit 1
fi

host_status="$(virsh -c "$libvirt_uri" net-dumpxml "$network" | python3 -c '
import sys
import xml.etree.ElementTree as ET

mac, ip, name = sys.argv[1:]
root = ET.fromstring(sys.stdin.read())
hosts = root.findall("./ip/dhcp/host")
matches = [host for host in hosts if host.get("mac", "").lower() == mac.lower()]

if not matches:
    print("absent")
elif len(matches) == 1 and matches[0].get("ip") == ip and matches[0].get("name") == name:
    print("matching")
else:
    print("conflict")
' "$mac" "$ip" "$name")"

host_xml="<host mac='${mac}' name='${name}' ip='${ip}'/>"

case "$action:$host_status" in
  ensure:matching|remove:absent)
    exit 0
    ;;
  ensure:conflict|remove:conflict)
    printf 'A different DHCP reservation already uses MAC %s on %s.\n' "$mac" "$network" >&2
    exit 1
    ;;
  ensure:absent|remove:matching)
    ;;
  *)
    printf 'Unexpected DHCP reservation state: %s\n' "$host_status" >&2
    exit 1
    ;;
esac

active="$(virsh -c "$libvirt_uri" net-info "$network" | awk -F: '$1 == "Active" {gsub(/[[:space:]]/, "", $2); print $2}')"
update_flags=(--config)

if [[ "$active" == "yes" ]]; then
  update_flags+=(--live)
elif [[ "$action" == "ensure" ]]; then
  printf 'Libvirt network %s is inactive; start it before adding the worker.\n' "$network" >&2
  exit 1
fi

if [[ "$action" == "ensure" ]]; then
  virsh -c "$libvirt_uri" net-update "$network" add ip-dhcp-host "$host_xml" "${update_flags[@]}"
else
  virsh -c "$libvirt_uri" net-update "$network" delete ip-dhcp-host "$host_xml" "${update_flags[@]}"
fi
