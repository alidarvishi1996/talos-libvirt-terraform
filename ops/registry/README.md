# Local Talos image registry

This Compose service runs CNCF Distribution Registry on the Ubuntu KVM host. It binds only to the existing Libvirt bridge address, 192.168.150.1:5000, so Talos VMs on talos-lab-net can reach it without exposing the registry on the host's LAN interfaces.

This is a private, pre-populated image store, not a pull-through cache. It serves only images that have been pushed into it. The root [README](../../README.md) contains the full end-to-end runbook for installing Docker, populating the registry from images already in the host Docker store, applying the Talos mirror configuration, verifying a pull from a node, and joining the worker.

The registry uses persistent data under runtime/data, TLS from a local CA, and bcrypt htpasswd authentication. The runtime directory contains private keys, credentials, and image layers; it is ignored by the repository's .gitignore.

## Start the registry

Run these commands from the repository root. The Libvirt network must be active first:

~~~bash
virsh -c qemu:///system net-info talos-lab-net
~~~

If the network is inactive, start it:

~~~bash
virsh -c qemu:///system net-start talos-lab-net
~~~

Generate a local CA, a server certificate for 192.168.150.1, and a random registry password:

~~~bash
bash ops/registry/bootstrap.sh
~~~

The script uses the Docker image httpd:2 to generate the bcrypt password file if it is not already in the host Docker store. Compose uses registry:3 and downloads it on the first start only if it is not already available locally.

Install the local CA where the Linux Docker Engine looks for registry trust roots:

~~~bash
sudo install -d -m 0755 /etc/docker/certs.d/192.168.150.1:5000
sudo install -m 0644 ops/registry/runtime/certs/ca.crt /etc/docker/certs.d/192.168.150.1:5000/ca.crt
~~~

Start the registry:

~~~bash
docker compose -f ops/registry/compose.yaml up -d
docker compose -f ops/registry/compose.yaml ps
~~~

Sign in from the host without putting the password in shell history:

~~~bash
source ops/registry/runtime/credentials.env
printf '%s' "$REGISTRY_PASSWORD" | docker login 192.168.150.1:5000 --username "$REGISTRY_USERNAME" --password-stdin
unset REGISTRY_PASSWORD
~~~

The credentials file and the htpasswd hash are local-only. Do not copy the runtime directory into Git. When `registry_mirror_enabled=true`, Terraform passes the registry CA certificate and username/password to Talos through its generated machine configuration. Terraform state can contain rendered configuration and credentials; keep it private and out of Git.

## Check and manage it

Confirm the TLS endpoint responds with an authentication challenge:

~~~bash
curl --cacert ops/registry/runtime/certs/ca.crt -i https://192.168.150.1:5000/v2/
~~~

An unauthenticated 401 response is expected. Docker login should succeed with the local credentials.

View logs:

~~~bash
docker compose -f ops/registry/compose.yaml logs --tail 100 registry
~~~

Registry data persists in runtime/data across container restarts and Compose down/up. Do not use docker compose down -v for routine restarts; it can delete registry data if the storage model changes.

## Network and trust notes

- The certificate is valid for IP 192.168.150.1. If the Libvirt subnet changes, update the Compose bind address, bootstrap certificate SAN, Docker trust directory, and Talos mirror endpoint together.
- Docker Engine uses /etc/docker/certs.d/192.168.150.1:5000/ca.crt for registry trust. Rootless Docker uses its user-specific certs.d directory instead.
- If Docker still reports an unknown CA after installing the certificate, restart Docker Engine when it is safe to do so and retry docker login.
- Terraform configures Talos to mirror `factory.talos.dev`, `ghcr.io`, and `registry.k8s.io` through this registry when `registry_mirror_enabled=true`. The configured `skipFallback` behavior makes a missing mirrored image fail instead of silently falling back to the public source.
- Image paths and tags are preserved after the registry host. For example, `registry.k8s.io/etcd:v3.7.4` is stored as `192.168.150.1:5000/etcd:v3.7.4`.
- `docker.io` and other registries are not mirrored by the current Talos configuration. Workloads using those sources need an explicit local image reference or an additional mirror configuration and matching images in this registry.

## References

- [CNCF Distribution deployment guide](https://distribution.github.io/distribution/about/deploying/)
- [CNCF Distribution configuration](https://distribution.github.io/distribution/about/configuration/)
- [Docker Engine registry certificates](https://docs.docker.com/engine/security/certificates/)
