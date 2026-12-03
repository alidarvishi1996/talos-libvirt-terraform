# Talos Linux Kubernetes on KVM/libvirt with Terraform

Terraform configuration for provisioning Talos Linux Kubernetes infrastructure on an Ubuntu host using KVM and Libvirt. The baseline topology has one schedulable control-plane node and one worker node.

The configuration uses the official Talos Terraform provider and the Libvirt provider. It does not use VMware, VirtualBox, or Vagrant.

## Current deployment

The baseline creates two Talos VMs on the same private Libvirt network. `talos-lab` at `192.168.150.10` is the control-plane node and remains schedulable for workloads. `talos-lab-worker` at `192.168.150.11` joins it as a worker. The control-plane scheduling taint is removed in the generated configuration.

This is a lab and learning setup, not a highly available production cluster. It has only one control-plane/etcd member; the worker does not provide control-plane redundancy. The VMs use a private Libvirt NAT network, so their APIs and workloads are not exposed directly to the LAN. Talos has no SSH shell; use `talosctl` for the Talos API and `kubectl` for Kubernetes.

## What Terraform manages

- A Talos Image Factory schematic with serial boot logging enabled.
- A Talos ISO download cache under the project-local .cache directory.
- A Libvirt storage pool and private NAT network with stable DHCP reservations for both nodes.
- An 80 GiB control-plane disk and a 40 GiB worker disk, with two headless KVM virtual machines.
- Shared Talos machine secrets and generated control-plane and worker configurations.
- Talos installation on both nodes, Kubernetes bootstrap on the control plane only, cluster health checks, and kubeconfig retrieval.

The ISO cache is outside the Libvirt pool. `terraform destroy` removes both VMs and their Libvirt volumes but keeps the cached ISO for the next apply.

## Architecture

~~~mermaid
flowchart LR
    TF[Terraform CLI] --> LP[Libvirt provider]
    TF --> TP[Talos provider]
    LP --> HOST[Ubuntu host: KVM and Libvirt]
    HOST --> NET[Private NAT network]
    NET --> CP[Talos control plane<br/>192.168.150.10]
    NET --> WK[Talos worker<br/>192.168.150.11]
    CP --> K8S[Kubernetes control plane]
    CP --> WORKLOADS[Schedulable workloads]
    WK --> WORKLOADS
    TP --> API[Talos APIs on both nodes]
    K8S --> KC[Kubeconfig output]
~~~

## Repository layout

| Path | Purpose |
| --- | --- |
| main.tf | Connects the modules and manages the persistent ISO cache. |
| providers.tf | Pins Terraform and provider requirements. |
| variables.tf | Deployment inputs and validation rules. |
| outputs.tf | Node addresses, selected installer image, and sensitive Talos/Kubernetes client configurations. |
| terraform.tfvars.example | Safe example values for a local deployment. |
| modules/talos_image | Talos Image Factory schematic and image URLs. |
| modules/libvirt | Storage pool, shared network, per-node volumes, DHCP reservations, and KVM domains. |
| modules/talos_cluster | Shared Talos secrets, per-role machine configuration, control-plane bootstrap, health check, and kubeconfig. |
| scripts/preflight.sh | Checks host tools, KVM access, and the Libvirt system connection. |
| scripts/cache-talos-iso.sh | Downloads and reuses the project-local Talos ISO cache. |
| scripts/cluster.sh | Starts, gracefully stops, force-stops, or reports the existing cluster VMs without provisioning them. |
| scripts/manage-libvirt-dhcp-host.sh | Adds or removes the worker DHCP reservation without restarting the active network. |
| ops/registry/compose.yaml | Runs the local authenticated OCI Registry on the Libvirt bridge. |
| ops/registry/bootstrap.sh | Creates the Registry CA, TLS certificate, password, and bcrypt htpasswd file. |
| ops/registry/README.md | Registry-specific setup, persistence, TLS, and troubleshooting details. |

## Versions

The configuration pins these stable provider releases:

| Component | Version |
| --- | --- |
| Terraform | 1.11 or newer |
| Talos Terraform provider | 0.12.0 |
| Libvirt Terraform provider | 0.9.9 |
| Talos Linux | v1.14.7 |
| Kubernetes | 1.37.0 |

The Kubernetes version is explicitly passed to the Talos machine-configuration data source. The default matches the version observed on the running cluster. Change Talos and Kubernetes versions together only after checking the Talos release compatibility information.

The provider lock file, .terraform.lock.hcl, is committed so Terraform uses the selected provider builds and checksums consistently.

## Requirements

- Ubuntu 22.04 or newer on an x86_64 host.
- Hardware virtualization enabled in firmware and visible to Ubuntu as vmx or svm.
- KVM available through /dev/kvm.
- Libvirt system connection available through qemu:///system.
- Terraform 1.11 or newer.
- curl, virsh, and kubectl. kubectl is used for post-deployment checks.
- Docker Engine and the Docker Compose plugin if you want to run the optional local registry.
- Internet access from the Ubuntu host for Image Factory metadata and uncached ISO downloads. Nodes need registry access, either through the optional local mirror or directly to the image sources.

Terraform installation instructions are maintained by HashiCorp: [Install Terraform](https://developer.hashicorp.com/terraform/install).

## Prepare the Ubuntu host

Install KVM, Libvirt, and the supporting tools:

~~~bash
sudo apt update
sudo apt install -y \
  qemu-system-x86 qemu-utils cpu-checker \
  libvirt-daemon-system libvirt-daemon-driver-qemu libvirt-daemon-driver-network \
  libvirt-daemon-config-network libvirt-clients virtinst \
  curl python3 bash-completion
sudo systemctl enable --now libvirtd
sudo usermod -aG libvirt,kvm "$USER"
~~~

QEMU packages provide the virtual machine emulator and qemu-img disk inspection tool. Libvirt packages provide the system daemon, QEMU and network drivers, NAT network configuration, and virsh/host-validation commands. cpu-checker provides the optional kvm-ok check. curl is used by the ISO cache script, Python 3 checks the DHCP reservation idempotently, and bash-completion provides shell completion support for talosctl.

Log out and back in so the new group membership takes effect. Then check hardware virtualization and the system Libvirt connection:

~~~bash
sudo virt-host-validate qemu
kvm-ok
virsh -c qemu:///system list --all
./scripts/preflight.sh
~~~

The preflight script checks for Terraform, virsh, kubectl, curl, Python 3, a visible CPU virtualization flag, read/write access to /dev/kvm, and access to qemu:///system.

### Install Docker Engine for the optional local registry

Skip this section if `docker info` and `docker compose version` already work for your user. The registry runs as a Docker Compose service on the Ubuntu host; it is not a Kubernetes workload. Follow Docker's official Ubuntu APT repository instructions to install Docker Engine and the Compose plugin:

~~~bash
sudo apt update
sudo apt install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

sudo tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker
docker version
docker compose version
~~~

The registry bootstrap script invokes Docker without `sudo`, so the account running it must be able to access the Docker socket. The common setup is:

~~~bash
sudo usermod -aG docker "$USER"
newgrp docker
docker info
~~~

Membership in the `docker` group grants root-equivalent access to the host; only add a trusted account. See [Docker Engine on Ubuntu](https://docs.docker.com/engine/install/ubuntu/) and [Linux post-installation steps](https://docs.docker.com/engine/install/linux-postinstall/).

The default QEMU UID and GID are 64055. Check the actual account on the host before applying:

~~~bash
id -u libvirt-qemu
id -g libvirt-qemu
~~~

If either value differs, set qemu_uid and qemu_gid in terraform.tfvars. Both VM disks and the shared ISO are assigned to the QEMU account. The Libvirt domains attach volume paths explicitly so Ubuntu's virt-aa-helper can account for them in each VM's AppArmor profile.

## Configure the deployment

Create your local variable file:

~~~bash
cp terraform.tfvars.example terraform.tfvars
~~~

Review the values before provisioning:

| Variable | Default | Notes |
| --- | --- | --- |
| cluster_name | talos-lab | Names the cluster and Libvirt resources. |
| talos_version | v1.14.7 | Talos release for the boot ISO and installer. |
| kubernetes_version | 1.37.0 | Kubernetes component version in generated machine configuration. |
| network_cidr | 192.168.150.0/24 | Must not overlap your LAN, VPN, or another Libvirt network. |
| vcpu | 4 | Virtual CPU count. |
| memory_mib | 8192 | VM memory in MiB. |
| system_disk_gib | 80 | Virtual qcow2 disk capacity. |
| worker_vcpu | 2 | Worker virtual CPU count. |
| worker_memory_mib | 4096 | Worker memory in MiB. |
| worker_system_disk_gib | 40 | Worker qcow2 disk capacity. |
| worker_vm_mac_address | 52:54:00:15:00:11 | Stable worker MAC address. |
| storage_pool_path | /var/lib/libvirt/images/talos-lab | Host directory for the ISO volume and system disk. |
| libvirt_uri | qemu:///system | Recommended system Libvirt connection on Ubuntu. |

The control plane and worker receive reserved addresses at offsets 10 and 11 in the configured subnet. With the default network, they use `192.168.150.10` and `192.168.150.11`; the gateway is `192.168.150.1`. The DHCP dynamic range is `.100` through `.200`.

The root module validates common inputs. Keep both system disks on a path that Libvirt can access and make sure the Ubuntu host has enough free disk space and memory for both guests. The defaults allocate 8 GiB to the control plane and 4 GiB to the worker.

## Initialize and review

Run Terraform from the repository root:

~~~bash
terraform init
terraform fmt -recursive
terraform validate
terraform plan
~~~

Review the plan before applying. On a fresh deployment it should include the Libvirt pool and network, one shared ISO volume, two system disks, two KVM domains, Talos configuration for both nodes, one control-plane bootstrap, a cluster health check, and a kubeconfig resource.

## Provision the cluster

Apply the reviewed plan:

~~~bash
terraform apply
~~~

Terraform performs the following sequence:

1. Creates the Talos Image Factory schematic and resolves the official ISO and installer URLs.
2. Downloads the ISO into `.cache` if it is not already cached, then uploads the cached file once into the Libvirt pool. Both VMs attach this ISO.
3. Creates separate qcow2 system disks and KVM VMs with host CPU passthrough, serial consoles, stable MAC addresses, and boot order that falls back from each empty disk to the shared ISO.
4. Starts both VMs and reserves `192.168.150.10` for the control plane and `192.168.150.11` for the worker.
5. Applies the control-plane configuration and installs Talos to `/dev/vda`.
6. Bootstraps Kubernetes on the control plane, then applies the worker configuration. The worker joins the existing cluster; it is not bootstrapped separately.
7. Waits for control-plane health and retrieves the kubeconfig.

The first apply can take several minutes while the ISO and Kubernetes images are downloaded. Later applies reuse the local ISO cache. Unless the optional local registry mirror is enabled and populated, both nodes need outbound access to the registries hosting their images.

## Start and stop the existing cluster without reprovisioning

Use the project helper to power the existing VMs on or off. It only calls `virsh`; it does not delete VM definitions, disks, Terraform state, or Kubernetes data:

~~~bash
./scripts/cluster.sh status
./scripts/cluster.sh down
./scripts/cluster.sh up
~~~

`down` asks Talos to shut down the worker first and the control plane second, then waits up to 180 seconds for each VM. If a VM does not respond, retry or use the immediate power-off command:

~~~bash
./scripts/cluster.sh force-down
~~~

`force-down` uses `virsh destroy`, which is equivalent to cutting power to those VMs. It preserves their definitions and disks, but use it only when graceful shutdown is stuck because the guest does not get to flush pending writes.

`up` starts the control-plane VM first and then the worker. Talos and Kubernetes start from the existing system disks; Terraform does not reinstall Talos or run bootstrap again. Give the nodes a few minutes, then check them:

~~~bash
talosctl health
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get nodes -o wide
~~~

For a non-default `cluster_name`, pass it to the helper explicitly:

~~~bash
CLUSTER_NAME=my-cluster ./scripts/cluster.sh down
CLUSTER_NAME=my-cluster ./scripts/cluster.sh up
~~~

Do not use `terraform destroy` to pause the cluster; it removes the VM disks and cluster data. Avoid running `terraform plan` or `terraform apply` while the VMs are intentionally down: the Libvirt configuration declares them as running, and Terraform's Talos resources also need the nodes' APIs during refresh. Run Terraform operations after `./scripts/cluster.sh up` and the nodes have recovered.

## Optional local OCI registry mirror

The optional Registry is a local image store, not a pull-through cache. It does not fetch a missing image from Docker Hub, GHCR, or another upstream registry. You copy the image references that the nodes need into it once; Talos then asks this Registry for those images. This keeps future node joins from downloading mirrored images from public registries. The Ubuntu host still needs Internet access for Terraform's Image Factory requests and for an ISO that is not already in `.cache`.

The Talos configuration mirrors these upstream registry hosts to `https://192.168.150.1:5000`:

| Upstream host | Example source image | Local Registry reference |
| --- | --- | --- |
| `factory.talos.dev` | `factory.talos.dev/metal-installer/<schematic>:v1.14.7` | `192.168.150.1:5000/metal-installer/<schematic>:v1.14.7` |
| `ghcr.io` | `ghcr.io/siderolabs/kubelet:v1.37.0` | `192.168.150.1:5000/siderolabs/kubelet:v1.37.0` |
| `registry.k8s.io` | `registry.k8s.io/kube-proxy:v1.37.0` | `192.168.150.1:5000/kube-proxy:v1.37.0` |

Repository paths and tags remain the same after the upstream hostname is removed. `docker.io` and other registry hosts are not mirrored by the current Talos configuration. A Pod's `image:` and `imageID:` continue to show its canonical upstream name even when containerd downloads it from the local mirror.

### 1. Start Docker Registry on the Libvirt bridge

The Compose service binds to `192.168.150.1:5000`, the gateway address of the default `talos-lab-net` network. Start the Terraform-managed network before creating the service:

~~~bash
virsh -c qemu:///system net-info talos-lab-net
~~~

If the network exists but is inactive, start it:

~~~bash
virsh -c qemu:///system net-start talos-lab-net
~~~

Generate the local CA, a server certificate with an IP SAN for `192.168.150.1`, a random Registry password, and the bcrypt `htpasswd` entry:

~~~bash
bash ops/registry/bootstrap.sh
~~~

The bootstrap script reuses a complete existing certificate set and credentials. It stops rather than overwriting a partial certificate set. It checks for the gateway IP on any active interface, so it does not depend on Libvirt assigning a particular `virbrN` bridge name. The first run uses `httpd:2` to generate the bcrypt file; Docker may download that image if it is not already present. The Compose service uses `registry:3` and may download it the first time it starts.

The bootstrap helper also requires `openssl`, `ip` (from `iproute2`), and `grep`. Install them if they are missing:

~~~bash
sudo apt install -y openssl iproute2 grep
~~~

Trust the local CA in Docker Engine before logging in or pushing images:

~~~bash
sudo install -d -m 0755 /etc/docker/certs.d/192.168.150.1:5000
sudo install -m 0644 ops/registry/runtime/certs/ca.crt /etc/docker/certs.d/192.168.150.1:5000/ca.crt
~~~

Start the service and check its status:

~~~bash
docker compose -f ops/registry/compose.yaml up -d
docker compose -f ops/registry/compose.yaml ps
~~~

Check that the HTTPS Registry API answers. An unauthenticated `401 Unauthorized` is expected because the service requires credentials:

~~~bash
curl --cacert ops/registry/runtime/certs/ca.crt -i https://192.168.150.1:5000/v2/
~~~

Authenticate without placing the password in shell history:

~~~bash
source ops/registry/runtime/credentials.env
printf '%s' "$REGISTRY_PASSWORD" | docker login 192.168.150.1:5000 --username "$REGISTRY_USERNAME" --password-stdin
~~~

The Registry persists image layers in `ops/registry/runtime/data`. Its CA private key, server private key, generated password, and `htpasswd` file are stored under `ops/registry/runtime/`; that entire directory is ignored by Git. Do not delete it if you want to keep the local images and registry identity. The Registry binds only to the Libvirt bridge address, so it is reachable by guests on that network and is not published on the host's LAN addresses.

### 2. Copy the already-downloaded node images into the Registry

The source images must already exist in the host Docker image store. The following command checks each source with `docker image inspect`, tags it with the local Registry hostname while preserving its repository path, and pushes it. It does not run `docker pull` and fails immediately if a source image is missing.

The list below matches the current tested Talos `v1.14.7` and Kubernetes `1.37.0` setup. `installer_image` is read from Terraform so its Image Factory schematic ID stays in sync with the current configuration. Update the versioned entries when changing the Kubernetes/Talos component versions or CNI image:

If you opened a new terminal since the Registry login, authenticate there before pushing:

~~~bash
source ops/registry/runtime/credentials.env
printf '%s' "$REGISTRY_PASSWORD" | docker login 192.168.150.1:5000 --username "$REGISTRY_USERNAME" --password-stdin
~~~

~~~bash
set -euo pipefail
registry="192.168.150.1:5000"
installer_image="$(terraform output -raw installer_image)"

images=(
  "$installer_image"
  "ghcr.io/siderolabs/flannel:v0.28.11"
  "ghcr.io/siderolabs/kubelet:v1.37.0"
  "registry.k8s.io/coredns/coredns:v1.14.7"
  "registry.k8s.io/etcd:v3.7.4"
  "registry.k8s.io/kube-apiserver:v1.37.0"
  "registry.k8s.io/kube-controller-manager:v1.37.0"
  "registry.k8s.io/kube-proxy:v1.37.0"
  "registry.k8s.io/kube-scheduler:v1.37.0"
  "registry.k8s.io/pause:3.10.2"
)

for source_ref in "${images[@]}"; do
  case "$source_ref" in
    factory.talos.dev/*|ghcr.io/*|registry.k8s.io/*) ;;
    *) printf 'Unsupported upstream image host: %s\n' "$source_ref" >&2; exit 1 ;;
  esac

  repository_path="${source_ref#*/}"
  target_ref="$registry/$repository_path"
  docker image inspect "$source_ref" >/dev/null || {
    printf 'Image is not already in the local Docker store: %s\n' "$source_ref" >&2
    exit 1
  }

  docker tag "$source_ref" "$target_ref"
  docker push "$target_ref"
done
~~~

Successful `docker push` output includes a digest for each image. The local Registry stores these as repositories such as `metal-installer/<schematic>`, `siderolabs/flannel`, `coredns/coredns`, and `kube-proxy`. Host utility images such as `httpd:2`, `registry:3`, `nginx:alpine`, or unrelated application images are not part of this node image set unless a workload needs them.

The endpoint and TLS certificate in this runbook are tied to the default `192.168.150.0/24` network. If you change the subnet, update the Compose bind address, the bootstrap script's expected gateway address, the certificate SAN, the Docker trust directory, and Terraform's `registry_endpoint` together.

### 3. Configure both Talos nodes to use the Registry

The root Terraform module reads the CA from `ops/registry/runtime/certs/ca.crt`. Supply the generated Registry credentials as environment variables so they are not written into `terraform.tfvars`:

~~~bash
source ops/registry/runtime/credentials.env
export TF_VAR_registry_mirror_enabled=true
export TF_VAR_registry_endpoint=192.168.150.1:5000
export TF_VAR_registry_username="$REGISTRY_USERNAME"
export TF_VAR_registry_password="$REGISTRY_PASSWORD"
test -s ops/registry/runtime/certs/ca.crt
terraform plan
~~~

Review the plan, then apply the reviewed configuration:

~~~bash
terraform apply
~~~

Terraform adds `machine.registries.mirrors` entries for `factory.talos.dev`, `ghcr.io`, and `registry.k8s.io`, plus the TLS CA and Basic Auth settings for the local endpoint. The current configuration sets `skipFallback = true`: a missing image in the local Registry fails instead of being silently downloaded from its public source. Enabling or changing the mirror applies Talos machine configuration to both nodes; it does not recreate the VMs or run Kubernetes bootstrap again. Keep the environment variables available to every `terraform plan` and `terraform apply` that refreshes this configuration.

Terraform state contains generated Talos machine configuration and can contain Registry credentials. Keep state files private and out of Git. Never commit `terraform.tfstate`, `.terraform/`, local `terraform.tfvars`, `ops/registry/runtime/`, `kubeconfig.yaml`, or `talosconfig.yaml`.

### 4. Prove pulls are served by the local Registry

First verify direct node-to-Registry TLS and authentication by pulling a local reference. Write the generated client configs if you have not already done so:

~~~bash
terraform output -raw kubeconfig > kubeconfig.yaml
terraform output -raw talosconfig > talosconfig.yaml
chmod 600 kubeconfig.yaml talosconfig.yaml
export TALOSCONFIG="$PWD/talosconfig.yaml"
talosctl -n 192.168.150.10 image pull 192.168.150.1:5000/pause:3.10.2 --namespace cri
talosctl -n 192.168.150.10 image list --namespace cri | grep '192.168.150.1:5000/pause'
~~~

Then test the actual upstream mirror mapping from the worker. `Always` makes kubelet resolve the manifest on every start even if the image layers are already cached. The Pod still declares the upstream `registry.k8s.io` reference; containerd should request its manifest from the local Registry:

~~~bash
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl run registry-mirror-check \\
  --image=registry.k8s.io/pause:3.10.2 \\
  --image-pull-policy=Always \\
  --restart=Never \\
  --overrides='{"spec":{"nodeName":"talos-lab-worker"}}'
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl wait --for=condition=Ready pod/registry-mirror-check --timeout=120s
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get pod registry-mirror-check -o wide
~~~

While the test runs, inspect the Registry access logs on the host:

~~~bash
docker compose -f ops/registry/compose.yaml logs --since=10m registry | grep -E 'pause|/v2/'
~~~

Look for a manifest request for `/v2/pause/manifests/3.10.2` during the test. That request in the local Registry log proves the worker used the mirror. `kubectl get pod -o yaml` and `imageID` normally continue to show `registry.k8s.io/pause:3.10.2`; Kubernetes retains the canonical image reference and does not report which mirror endpoint served it. Remove the test Pod afterward:

~~~bash
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl delete pod registry-mirror-check
~~~

The mirror only covers the three configured upstream hosts. For a workload from `docker.io` or another host, either use a reference already hosted at the local Registry or add a matching Talos mirror and seed its image before deploying it.

## Add the worker to an existing single-node deployment

This repository currently models one control-plane VM and one worker VM. The worker has a stable reservation at `192.168.150.11` and joins the API at `192.168.150.10:6443`. Before applying the worker configuration, confirm that every image in the list above has been pushed and that the local Registry is reachable. Keep the mirror environment variables set in the same shell:

~~~bash
source ops/registry/runtime/credentials.env
export TF_VAR_registry_mirror_enabled=true
export TF_VAR_registry_endpoint=192.168.150.1:5000
export TF_VAR_registry_username="$REGISTRY_USERNAME"
export TF_VAR_registry_password="$REGISTRY_PASSWORD"
terraform plan
~~~

When the mirror is already enabled on the existing control plane, the plan should add the worker disk/domain, DHCP reservation helper, worker Talos configuration, and outputs without replacing the existing network, control-plane domain, control-plane disk, or bootstrap. If the mirror is being enabled in this same change, an in-place control-plane machine-configuration update can also be expected. Review any planned changes carefully; stop if Terraform proposes replacement/destruction of existing control-plane resources or an unexpected bootstrap.

After reviewing the plan, apply it:

~~~bash
terraform apply
~~~

Terraform creates the worker DHCP reservation with `virsh net-update`, starts its VM, applies the worker machine configuration using the existing cluster secrets, and waits for the existing control-plane bootstrap. The worker joins as a worker; Terraform does not bootstrap it as a second control plane. Confirm the result:

~~~bash
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get nodes -o wide
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get pods -A -o wide
talosctl -n 192.168.150.11 health
~~~

Both Kubernetes nodes should become `Ready`. This configuration has only one etcd/control-plane member and is not highly available. It currently declares one worker; adding further workers requires extending the Terraform module and DHCP reservation model.

## Retrieve credentials and verify the cluster

After apply completes, write the generated client configurations to local files:

~~~bash
terraform output node_ip
terraform output worker_node_ip
terraform output -raw installer_image
terraform output -raw kubeconfig > kubeconfig.yaml
terraform output -raw talosconfig > talosconfig.yaml
chmod 600 kubeconfig.yaml talosconfig.yaml
~~~

Inspect Kubernetes with kubectl:

~~~bash
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get nodes -o wide
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get pods -A -o wide
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get node talos-lab -o jsonpath='{.spec.taints}'
~~~

Both nodes should become `Ready`. The control-plane taint check should return no taints. If `cluster_name` was changed, use the resulting control-plane and worker node names in commands that address them.

Kubeconfig and talosconfig are administrator credentials. Keep them private and do not commit them.

## Inspect Talos with talosctl

Install the talosctl binary matching the configured Talos release. This example reads the selected version from Terraform output and verifies the published checksum before installing:

~~~bash
set -eu
talos_version="$(terraform output -raw talos_version)"
talosctl_tmp="$(mktemp -d)"
trap 'rm -rf "$talosctl_tmp"' EXIT
cd "$talosctl_tmp"
curl --fail --location --remote-name "https://github.com/siderolabs/talos/releases/download/$talos_version/talosctl-linux-amd64"
curl --fail --location "https://github.com/siderolabs/talos/releases/download/$talos_version/sha256sum.txt" --output sha256sum.txt
grep -F '  talosctl-linux-amd64' sha256sum.txt > talosctl.sha256
sha256sum --check talosctl.sha256
sudo install -m 0755 talosctl-linux-amd64 /usr/local/bin/talosctl
talosctl version --client
~~~

From the project directory, point talosctl at the generated client configuration:

~~~bash
export TALOSCONFIG="$PWD/talosconfig.yaml"
talosctl version
talosctl health
talosctl get members
talosctl get disks
talosctl services
talosctl containers --namespace cri
talosctl logs kubelet --tail 30
~~~

Follow a service log while troubleshooting and press Ctrl+C to stop:

~~~bash
talosctl logs kubelet --follow
talosctl logs containerd --follow
~~~

To enable Bash completion for your user, install the completion script and start a new shell:

~~~bash
mkdir -p "$HOME/.local/share/bash-completion/completions"
talosctl completion bash > "$HOME/.local/share/bash-completion/completions/talosctl"
~~~

Talos has no SSH user or password. Use talosctl to inspect and manage the operating system.

## Troubleshooting

### Talos ISO download or upload fails

The download cache is stored in .cache and keyed by the ISO URL. A successful download is kept across terraform destroy runs; an interrupted download remains as a .part file and is downloaded again on the next apply.

Check the local cache:

~~~bash
ls -lh .cache/talos-*.iso
file .cache/talos-*.iso
~~~

If Terraform reports a Libvirt stream error such as PROTOCOL_ERROR while uploading the ISO, first confirm that the cached ISO exists and is non-empty, then retry terraform apply. terraform destroy deletes the Libvirt ISO volume, but it does not delete the project-local cache.

### Libvirt reports an immutable volume or ISO format mismatch

Libvirt storage volumes cannot be updated in place. The ISO volume declares format iso and the system disk declares qcow2, matching Libvirt's readback format. If a volume from an earlier configuration has stale metadata, Terraform may report an inconsistent result such as raw versus iso or Update Not Supported.

Review the replacement plan before applying it:

~~~bash
terraform plan -replace=module.libvirt.libvirt_volume.talos_iso
~~~

If the plan is correct, apply the same replacement:

~~~bash
terraform apply -replace=module.libvirt.libvirt_volume.talos_iso
~~~

The VM is recreated when its attached ISO volume changes. Replacing the system disk deletes the Talos installation and Kubernetes data on that disk; review the plan carefully before replacing it.

### The VM fails to start with Permission denied

Check the volume ownership and the QEMU account:

~~~bash
id -u libvirt-qemu
id -g libvirt-qemu
sudo virsh -c qemu:///system domblklist talos-lab
sudo stat -c '%U:%G %a %n' /var/lib/libvirt/images/talos-lab/*
sudo journalctl -k --since '15 minutes ago' | grep -i apparmor
~~~

Set qemu_uid and qemu_gid to the account IDs reported by the host. Check the kernel log for a file-access denial that names the VM disk or ISO. An AppArmor audit entry with operation=ptrace and peer=vscode describes a denied process-inspection request; by itself, it does not show that QEMU was denied access to the disk. Do not solve a file-access problem by disabling AppArmor or making the storage directory world-writable.

### Terraform times out waiting for the node IP

Check that the domain exists and is running, that its interface is attached to the expected network, and that the DHCP reservation matches its MAC address:

~~~bash
virsh -c qemu:///system list --all
virsh -c qemu:///system domstate talos-lab
virsh -c qemu:///system domiflist talos-lab
virsh -c qemu:///system net-info talos-lab-net
virsh -c qemu:///system net-dumpxml talos-lab-net
virsh -c qemu:///system net-dhcp-leases talos-lab-net
~~~

The domains use serial consoles rather than graphical displays:

~~~bash
virsh -c qemu:///system console talos-lab
virsh -c qemu:///system console talos-lab-worker
~~~

Press Ctrl+] to exit the console. Read the Talos boot messages to see whether it reached maintenance mode, obtained an address, and detected the system disk. If virsh reports that the domain does not exist, inspect the Terraform plan and apply error; the VM may have failed before it was defined.

A missing DHCP lease means the guest has not completed DHCP on that interface. Confirm that domiflist shows the expected MAC and network before changing the subnet or recreating resources.

### Talos configuration apply fails with no route to host

The Talos provider must reach the Talos API at the reserved node address on port 50000. Check that the VM is still running, inspect its DHCP lease and serial console, and confirm the network interface is attached to the expected Libvirt network. A VM reboot or a Talos boot failure can interrupt the API connection while Terraform is waiting.

### Bootstrap reports that bootstrap is not available yet

Bootstrap is available only after Talos has applied the machine configuration and etcd is ready. Inspect the serial console first. Once the Talos API is reachable with talosconfig, check health and services:

~~~bash
talosctl health
talosctl services
talosctl logs etcd --tail 100
~~~

After resolving the underlying boot or connectivity issue, review terraform plan and rerun terraform apply. Avoid repeating bootstrap blindly or destroying a disk that may contain an initialized cluster.

### Talos rejects the unattended install or scheduling configuration

Keep the installation and scheduling patches aligned with the Talos version. This configuration uses UnattendedInstallConfig to select the installer and /dev/vda, then KubeNodeConfig to remove the control-plane taint. Do not combine UnattendedInstallConfig with an older machine.install patch, or set the deprecated allowSchedulingOnControlPlanes field at the same time as the KubeNodeConfig taint patch.

### The VM has no graphical display or SSH access

This VM is intentionally headless. virsh domdisplay returning “No graphical display found” is expected. Use virsh console for boot output, talosctl for the Talos API, and kubectl for Kubernetes.

### The system disk is unexpectedly tiny or has the wrong format

Check the capacity and format from Libvirt and QEMU:

~~~bash
sudo virsh -c qemu:///system vol-info talos-lab-system.qcow2 --pool talos-lab
sudo qemu-img info /var/lib/libvirt/images/talos-lab/talos-lab-system.qcow2
~~~

The default control-plane virtual capacity is 80 GiB; the worker disk is 40 GiB. Both formats should be qcow2. A volume only a few KiB in size cannot hold Talos partitions. The module calculates capacity in bytes and explicitly declares qcow2. Replacing the control-plane disk deletes the installation and cluster data; replacing the worker disk removes that node's local state. Inspect `terraform plan` before applying either replacement.

## Network and access model

The VM is connected to a private Libvirt NAT network. The Ubuntu host can connect to the Talos and Kubernetes APIs using the private node address; other LAN clients cannot reach those APIs by default. Configure a separate bridge or carefully designed port forwarding only if remote access is required.

The serial console is for observing boot messages, not an interactive Linux shell. Talos does not provide SSH access.

## Terraform state and public-repository safety

Terraform state contains Talos machine secrets, generated machine configuration, and administrator credentials. Treat terraform.tfstate, kubeconfig.yaml, talosconfig.yaml, and local terraform.tfvars as sensitive. The repository .gitignore excludes these files, the Terraform working directory, and the ISO cache. The provider lock file is intentionally tracked.

Before the first commit, review the staged file list and confirm that no state, credential, cache, or local variable file is included. If a secret has ever been committed, removing the file in a later commit is not enough; rotate the affected credentials.

For shared or long-lived deployments, use a protected remote Terraform backend with encryption and access controls.

## Destroy the deployment

To remove the resources managed by this project:

~~~bash
terraform destroy
~~~

This removes both VMs and their system disks, the worker DHCP reservation, the Libvirt ISO volume, NAT network, and storage pool. The local `.cache` copy of the ISO remains. Kubernetes data stored on the control-plane disk and worker-local data will be lost.

## References

- [Talos Terraform provider](https://registry.terraform.io/providers/siderolabs/talos/0.12.0)
- [Libvirt Terraform provider](https://registry.terraform.io/providers/dmacvicar/libvirt/0.9.9)
- [Talos Image Factory](https://factory.talos.dev/)
- [Talos documentation](https://docs.siderolabs.com/talos/)
- [Talos v1.14 machine configuration reference](https://docs.siderolabs.com/talos/v1.14/reference/configuration/v1alpha1/config)
- [CNCF Distribution deployment guide](https://distribution.github.io/distribution/about/deploying/)
- [Docker Engine installation on Ubuntu](https://docs.docker.com/engine/install/ubuntu/)
- [Kubernetes image pull policy](https://kubernetes.io/docs/concepts/containers/images/#image-pull-policy)
- [Terraform installation](https://developer.hashicorp.com/terraform/install)
