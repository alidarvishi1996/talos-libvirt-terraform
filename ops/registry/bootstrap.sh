#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

registry_dir="ops/registry"
runtime_dir="$registry_dir/runtime"
certs_dir="$runtime_dir/certs"
auth_dir="$runtime_dir/auth"
data_dir="$runtime_dir/data"
credentials_file="$runtime_dir/credentials.env"

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

[[ -f "$registry_dir/compose.yaml" ]] || fail "Run this script from the repository root."

for command_name in docker openssl ip grep; do
  command -v "$command_name" >/dev/null 2>&1 || fail "Required command not found: $command_name"
done

ip -o -4 addr show 2>/dev/null | grep -Eq '^[0-9]+: [^ ]+ inet 192\.168\.150\.1/' || fail "No active host interface has address 192.168.150.1. Start talos-lab-net first."
docker info >/dev/null 2>&1 || fail "Docker Engine is unavailable to this user. Check Docker service/socket permissions."
docker compose version >/dev/null 2>&1 || fail "Docker Compose plugin is required."

mkdir -p "$certs_dir" "$auth_dir" "$data_dir"
chmod 700 "$runtime_dir" "$certs_dir" "$auth_dir" "$data_dir"

certs_complete=true
for cert_file in ca.key ca.crt registry.key registry.crt; do
  [[ -s "$certs_dir/$cert_file" ]] || certs_complete=false
done

if [[ "$certs_complete" != true ]]; then
  for cert_file in ca.key ca.crt registry.key registry.crt; do
    [[ ! -e "$certs_dir/$cert_file" ]] || fail "Partial certificate set found. Preserve it or remove ops/registry/runtime/certs contents before regenerating."
  done

  openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes -subj "/CN=Talos Lab Registry CA" -keyout "$certs_dir/ca.key" -out "$certs_dir/ca.crt"
  openssl req -new -newkey rsa:3072 -nodes -sha256 -subj "/CN=192.168.150.1" -keyout "$certs_dir/registry.key" -out "$certs_dir/registry.csr"
  cat > "$certs_dir/registry.ext" <<'EXT'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=IP:192.168.150.1
EXT
  openssl x509 -req -in "$certs_dir/registry.csr" -CA "$certs_dir/ca.crt" -CAkey "$certs_dir/ca.key" -CAcreateserial -out "$certs_dir/registry.crt" -days 825 -sha256 -extfile "$certs_dir/registry.ext"
  rm -f "$certs_dir/registry.csr" "$certs_dir/registry.ext" "$certs_dir/ca.srl"
fi

chmod 600 "$certs_dir/ca.key" "$certs_dir/registry.key"
chmod 644 "$certs_dir/ca.crt" "$certs_dir/registry.crt"

if [[ ! -s "$credentials_file" ]]; then
  registry_password="$(openssl rand -hex 32)"
  cat > "$credentials_file" <<EOF
REGISTRY_USERNAME=talos-registry
REGISTRY_PASSWORD=$registry_password
EOF
fi

# The local credentials file contains generated shell-safe values.
source "$credentials_file"
[[ -n "$REGISTRY_USERNAME" && -n "$REGISTRY_PASSWORD" ]] || fail "Registry credentials file is incomplete."

temporary_htpasswd="$auth_dir/htpasswd.tmp"
printf '%s\n' "$REGISTRY_PASSWORD" | docker run --rm -i --entrypoint htpasswd httpd:2 -Bni "$REGISTRY_USERNAME" > "$temporary_htpasswd"
mv "$temporary_htpasswd" "$auth_dir/htpasswd"
chmod 600 "$credentials_file" "$auth_dir/htpasswd"

printf 'Registry TLS and authentication files are ready under %s.\n' "$runtime_dir"
printf 'Credentials are stored locally in %s (ignored by Git).\n' "$credentials_file"
