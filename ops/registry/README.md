# Local Talos image registry

This Compose service runs CNCF Distribution Registry on the Ubuntu KVM host. It binds to the Libvirt gateway address and port calculated from the root Terraform inputs, so guests on that private network can reach it without publishing the Registry on the host's LAN interfaces.

The Registry is an authenticated image store, not a pull-through cache. It serves only images that have been pushed into it. The root [README](../../README.md) contains the full image-copy and mirror-verification procedure.

Registry layers, TLS keys, and credentials are stored under `runtime/`. That directory is ignored by Git and is separate from Terraform-managed infrastructure. `terraform destroy` removes the Libvirt network and VMs, but leaves the Registry files on the host.

## Start the Registry

Run the following from the repository root. After a full `terraform destroy`, first recreate the network so the Registry can bind to its gateway:

If `registry_mirror_enabled` is already `true` in `terraform.tfvars`, Terraform still validates the Registry credentials for this targeted apply. Load them before running Terraform. If this is a fresh setup without the CA yet, keep the example value `false` until after the network and Registry have been prepared.

~~~bash
source ops/registry/runtime/credentials.env
export TF_VAR_registry_username="$REGISTRY_USERNAME"
export TF_VAR_registry_password="$REGISTRY_PASSWORD"
~~~

Then recreate the network:

~~~bash
terraform init
terraform apply -target=module.libvirt.libvirt_network.this
~~~

The targeted apply can also resolve or download the ISO cache because the Libvirt module depends on it. It does not create the virtual machines or bootstrap Kubernetes. Read the endpoint values Terraform calculated:

~~~bash
libvirt_uri="$(terraform output -raw libvirt_uri)"
network_name="$(terraform output -raw network_name)"
registry="$(terraform output -raw registry_endpoint)"
virsh -c "$libvirt_uri" net-info "$network_name"
~~~

Create or reuse the local CA, Registry certificate, credentials, and Compose environment file:

~~~bash
bash ops/registry/bootstrap.sh
~~~

The script reads `registry_endpoint` from Terraform output. It reuses complete existing certificates and credentials; if the address changes, it stops when the certificate SAN does not cover the new gateway. It then writes the bind address and port into the ignored `runtime/compose.env` file.

Install the CA into Docker Engine's trust directory, then start the service using the generated Compose environment:

~~~bash
registry="$(terraform output -raw registry_endpoint)"
sudo install -d -m 0755 "/etc/docker/certs.d/$registry"
sudo install -m 0644 ops/registry/runtime/certs/ca.crt "/etc/docker/certs.d/$registry/ca.crt"
docker compose --env-file ops/registry/runtime/compose.env -f ops/registry/compose.yaml up -d --force-recreate
docker compose --env-file ops/registry/runtime/compose.env -f ops/registry/compose.yaml ps
~~~

Check the HTTPS endpoint. An unauthenticated `401 Unauthorized` is expected because the Registry requires credentials:

~~~bash
registry="$(terraform output -raw registry_endpoint)"
curl --cacert ops/registry/runtime/certs/ca.crt -i "https://$registry/v2/"
~~~

Authenticate without putting the password in shell history:

~~~bash
source ops/registry/runtime/credentials.env
registry="$(terraform output -raw registry_endpoint)"
printf '%s' "$REGISTRY_PASSWORD" | docker login "$registry" --username "$REGISTRY_USERNAME" --password-stdin
unset REGISTRY_PASSWORD
~~~

The helper needs Docker Engine and Compose, OpenSSL, `ip` from `iproute2`, `awk`, and `grep`. It invokes Docker as the current user. See the Docker post-installation instructions in the root README if the account cannot access the Docker socket.

## Configure Talos to use it

Before a full Terraform apply with the mirror enabled, make sure the Registry is running, its CA exists at `ops/registry/runtime/certs/ca.crt`, and all required images have been pushed. Set this in the ignored `terraform.tfvars`:

~~~hcl
registry_mirror_enabled  = true
registry_mirror_endpoint = null
registry_ca_file         = "ops/registry/runtime/certs/ca.crt"
~~~

Keep the credentials in the environment rather than the tfvars file:

~~~bash
source ops/registry/runtime/credentials.env
export TF_VAR_registry_username="$REGISTRY_USERNAME"
export TF_VAR_registry_password="$REGISTRY_PASSWORD"
terraform plan
~~~

For this bundled local Registry, leave `registry_mirror_endpoint = null`; Terraform calculates the endpoint from `network_cidr`, `gateway_host_offset`, and `registry_port`. Set `registry_ca_file` to `ops/registry/runtime/certs/ca.crt` and export both credentials as shown above. Terraform adds mirror rules for the hosts selected by `registry_mirror_sources` (five hosts by default), with the configured CA and authentication. `skipFallback` is enabled, so a missing local image fails rather than silently pulling from the public source. If you use an external registry endpoint instead, follow the public/private endpoint examples in the root README and skip this bundled Registry setup.

## Persistence and network changes

- Registry data persists in `runtime/data` across container restarts and Compose down/up. Do not use `docker compose down -v` for routine stops.
- To restart it, use the same `--env-file` and Compose file arguments shown above.
- Keep `runtime/` backed up if you need to preserve image layers and the Registry's TLS identity.
- If you change the network CIDR or gateway offset, bootstrap will detect the changed endpoint. Back up `runtime/`, rotate the Registry certificate so its IP SAN matches the new gateway, reinstall the CA in Docker's trust directory, and apply the new CA and endpoint to Talos.
- Docker Engine uses `/etc/docker/certs.d/<registry-host:port>/ca.crt`; rootless Docker uses its user-specific certificate directory.
- Image paths and tags are preserved after the Registry endpoint. For example, `registry.k8s.io/etcd:<tag>` is stored as `<registry_endpoint>/etcd:<tag>`.
- Docker Hub references are stored under their canonical repository path; for example, `docker.io/library/nginx:alpine` maps to `<registry_endpoint>/library/nginx:alpine`.
- Quay references keep their namespace path; for example, `quay.io/example/app:1.0` maps to `<registry_endpoint>/example/app:1.0`.
- The mirror does not cover other upstream hosts unless you add a corresponding Talos mirror entry and seed those images locally.

## References

- [CNCF Distribution deployment guide](https://distribution.github.io/distribution/about/deploying/)
- [CNCF Distribution configuration](https://distribution.github.io/distribution/about/configuration/)
- [Docker Engine registry certificates](https://docs.docker.com/engine/security/certificates/)
