# Talos Linux Kubernetes on KVM/libvirt with Terraform

Terraform configuration for provisioning Talos Linux Kubernetes infrastructure on an Ubuntu host using KVM and Libvirt. Node names and per-node settings are defined in maps, so a deployment can contain one or more control-plane nodes and any number of workers. Cluster network CIDRs and the Kubernetes DNS domain are configurable in `terraform.tfvars`.

The configuration uses the official Talos Terraform provider and the Libvirt provider. It does not use VMware, VirtualBox, or Vagrant.

## Current deployment

The example configuration creates one control plane and one worker on a private Libvirt network. Their sample names are `talos-lab` and `talos-lab-worker`; addresses are calculated from each node's host offset in `network_cidr`. Every configured control plane is schedulable for workloads. The selected `bootstrap_control_plane` is the only node Terraform bootstraps; the other control planes and workers join that cluster.

For etcd quorum, use one control plane or an odd count such as three or five. When using multiple control planes, set `cluster_api_endpoint` to a stable, reachable VIP or load-balancer URL; this project does not create that endpoint. The sample one-control-plane topology is a lab setup without control-plane redundancy. The VMs use a private Libvirt NAT network, so their APIs and workloads are not exposed directly to the LAN. Talos has no SSH shell; use `talosctl` for the Talos API and `kubectl` for Kubernetes.

## What Terraform manages

- A Talos Image Factory schematic with serial boot logging enabled.
- A Talos ISO download cache under the project-local .cache directory.
- A Libvirt storage pool and private NAT network with stable DHCP reservations for every node.
- Per-node qcow2 disks and headless KVM virtual machines from the `control_planes` and `workers` maps.
- Shared Talos machine secrets and generated role-specific configuration for every node.
- Talos installation on all nodes, one-time Kubernetes bootstrap on the selected control plane, cluster health checks, and kubeconfig retrieval.

The ISO cache is outside the Libvirt pool. `terraform destroy` removes all VMs and their Libvirt volumes but keeps the cached ISO for the next apply.

## Architecture

~~~mermaid
flowchart LR
    TF[Terraform CLI] --> LP[Libvirt provider]
    TF --> TP[Talos provider]
    LP --> HOST[Ubuntu host: KVM and Libvirt]
    HOST --> NET[Private NAT network]
    NET --> CP[Talos control planes<br/>one or more]
    NET --> WK[Talos workers<br/>zero or more]
    CP --> K8S[Kubernetes control plane and etcd]
    CP --> WORKLOADS[Schedulable workloads]
    WK --> WORKLOADS
    TP --> API[Talos APIs on all nodes]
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
| modules/talos_cluster | Shared Talos secrets, per-node role configuration, one-time control-plane bootstrap, health checks, and kubeconfig. |
| scripts/preflight.sh | Checks host tools, KVM access, and the Libvirt system connection. |
| scripts/cache-talos-iso.sh | Downloads and reuses the project-local Talos ISO cache. |
| scripts/cluster.sh | Starts, gracefully stops, force-stops, or reports the existing cluster VMs without provisioning them. |
| scripts/manage-libvirt-dhcp-host.sh | Adds or removes a node DHCP reservation without restarting the active network. |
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

The Kubernetes version is explicitly passed to the Talos machine-configuration data source. Set both Talos and Kubernetes versions in `terraform.tfvars`; change them together only after checking Talos release compatibility.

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

The example `terraform.tfvars` records UID `64055` and GID `991` from the Ubuntu host used for this lab. Check the actual account on your own host before applying:

~~~bash
id -u libvirt-qemu
id -g libvirt-qemu
~~~

If either value differs, set qemu_uid and qemu_gid in terraform.tfvars. Both VM disks and the shared ISO are assigned to the QEMU account. The Libvirt domains attach volume paths explicitly so Ubuntu's virt-aa-helper can account for them in each VM's AppArmor profile.

## Configure the deployment

`variables.tf` declares the inputs Terraform accepts. Required deployment inputs have no `default`, so Terraform cannot silently choose names, addresses, VM sizes, or versions. `cluster_api_endpoint` is optional for a single control plane and must be set to a stable endpoint for multiple control planes. `terraform.tfvars` supplies the values for your machine. The example file is a template; copy it once and edit the local copy:

~~~bash
cp -n terraform.tfvars.example terraform.tfvars
~~~

The example values reproduce the two-node lab described here. These are sample values, not Terraform defaults. The real local `terraform.tfvars` is ignored by Git.

| Group | Required variables | What they control |
| --- | --- | --- |
| Cluster identity | `cluster_name`, `cluster_domain`, `bootstrap_control_plane`; optional `cluster_api_endpoint` | Kubernetes cluster name, DNS domain, and the one node that initializes etcd. For multiple control planes, set the API URL to a stable VIP or load balancer. |
| Node inventory | `control_planes`, `workers` | Maps keyed by each VM's stable hostname. Every entry defines its network host offset, MAC address, vCPU, memory, and system disk. |
| Kubernetes networks | `pod_subnets`, `service_subnets` | Pod and Service CIDR lists written to each Talos node's `KubeNetworkConfig`. Choose them before the first bootstrap. |
| Versions | `talos_version`, `talos_platform`, `kubernetes_version` | Pinned Talos Image Factory platform and Kubernetes component versions. |
| Libvirt and storage | `libvirt_uri`, `storage_pool_name`, `storage_pool_path`, `network_name` | Which Libvirt connection, storage pool, host directory, and virtual network Terraform manages. |
| Network plan | `network_cidr`, `gateway_host_offset`, `dhcp_start_host_offset`, `dhcp_end_host_offset`, plus each node's `host_offset` | One IPv4 subnet. Terraform calculates the gateway and node IPs with `cidrhost`; every node address must be unique and outside the dynamic DHCP range. |
| Host file access | `qemu_uid`, `qemu_gid` | Numeric UID and GID that must own VM disks and the shared ISO so QEMU can read them. Read these from the Ubuntu host. |
| Install media | `talos_install_disk` | Guest block device where Talos installs, such as `/dev/vda`. |
| Optional image mirror | `registry_mirror_enabled`, `registry_mirror_sources`, `registry_mirror_endpoint`, `registry_port`, `registry_ca_file` | Whether to enable mirroring, which upstream hosts to redirect, the optional destination endpoint, the local default port, and an optional custom CA file. |

When `registry_mirror_endpoint = null`, Terraform uses the Libvirt gateway and `registry_port`, which is convenient for the bundled local Registry. Set `registry_mirror_endpoint` to a hostname or IPv4 address, with an optional port and no `https://`, to use another reachable HTTPS OCI registry. The `registry_ca_file` is optional: set it when the endpoint uses a private or custom CA; leave it null for a publicly trusted certificate. Credentials are also optional. For an authenticated destination, provide both `TF_VAR_registry_username` and `TF_VAR_registry_password`; for an unauthenticated public destination, leave both unset. Credentials are deliberately not stored in `terraform.tfvars`.

For a public registry endpoint with a publicly trusted TLS certificate, the essential settings are:

~~~hcl
registry_mirror_enabled  = true
registry_mirror_endpoint = "mirror.example.net"
registry_ca_file         = null
~~~

For a private endpoint with a custom CA and authentication, set the endpoint and CA path in `terraform.tfvars`, then export both credentials in the Terraform shell:

~~~hcl
registry_mirror_enabled  = true
registry_mirror_endpoint = "registry.internal.example:5443"
registry_ca_file         = "path/to/private-registry-ca.crt"
~~~

~~~bash
read -rp "Registry username: " TF_VAR_registry_username
read -rsp "Registry password: " TF_VAR_registry_password; printf '\n'
export TF_VAR_registry_username TF_VAR_registry_password
~~~

The source list defaults to the five hosts in the Registry table below. `registry_mirror_sources` contains registry hostnames, such as `docker.io` or `mcr.microsoft.com`; it does not contain image paths such as `library/nginx`. Add a hostname to this set to route all image pulls from that upstream through the configured endpoint. For example:

~~~hcl
registry_mirror_sources = [
  "factory.talos.dev",
  "ghcr.io",
  "registry.k8s.io",
  "docker.io",
  "quay.io",
  "mcr.microsoft.com",
]
~~~

After changing the set, review `terraform plan` and apply it to update the Talos machine configuration on every configured node. Talos generates the matching CRI registry settings, and containerd reads registry host configuration updates without a manual containerd restart or node reboot. This changes where a pull is sent; it does not copy or cache images. The destination must be reachable from every Talos node and already contain the requested repository paths because the bundled Registry is not a pull-through proxy. Credential changes are a separate case: Talos v1.14 documents that updated registry authentication may require a node reboot before CRI uses it.

Each node map key becomes the Libvirt domain name and Talos/Kubernetes hostname. For example, the map key `cp-02` identifies one control-plane VM; its `host_offset` selects its IP, while its `mac_address` and capacity values describe that VM. Add or remove map entries to change the node inventory. Use unique MAC addresses and offsets, and keep every node address outside the gateway and DHCP range.

`cluster_name` and `cluster_domain` are different settings: the first identifies the Kubernetes cluster, and the second is the DNS suffix for Kubernetes Services. `pod_subnets` and `service_subnets` are separate CIDR lists. They must not overlap each other or the Libvirt node network. These settings are shared by all nodes and should be selected before bootstrap; changing them on a running cluster is a Kubernetes network migration, not a routine VM update.

For three control planes, add two more entries and point `cluster_api_endpoint` at a stable VIP or load balancer that forwards TCP 6443 to the control planes. Each entry has its own offset, MAC, and VM sizing:

~~~hcl
control_planes = {
  "cp-01" = { host_offset = 10, mac_address = "52:54:00:15:00:10", vcpu = 4, memory_mib = 8192, system_disk_gib = 80 }
  "cp-02" = { host_offset = 12, mac_address = "52:54:00:15:00:12", vcpu = 4, memory_mib = 8192, system_disk_gib = 80 }
  "cp-03" = { host_offset = 13, mac_address = "52:54:00:15:00:13", vcpu = 4, memory_mib = 8192, system_disk_gib = 80 }
}

bootstrap_control_plane = "cp-01"
cluster_api_endpoint     = "https://k8s.example.net:6443"
~~~

The bootstrap node must stay in the `control_planes` map and remain selected in `bootstrap_control_plane`. This project does not create or manage a load balancer.

The input flow is: a `variable` block declares and validates an input; `terraform.tfvars` assigns its value; root `main.tf` reads it as `var.name`; module arguments pass it into the relevant module; resources and data sources use it. Outputs expose maps such as `control_plane_nodes`, `worker_nodes`, and `node_ips`.

Terraform automatically loads `terraform.tfvars`, so ordinary commands need no `-var-file` option:

~~~hcl
cluster_domain  = "cluster.local"
pod_subnets     = ["10.244.0.0/16"]
service_subnets = ["10.96.0.0/12"]

control_planes = {
  "cp-01" = {
    host_offset     = 10
    mac_address     = "52:54:00:15:00:10"
    vcpu            = 4
    memory_mib      = 8192
    system_disk_gib = 80
  }
}

workers = {
  "worker-01" = {
    host_offset     = 11
    mac_address     = "52:54:00:15:00:11"
    vcpu            = 2
    memory_mib      = 4096
    system_disk_gib = 40
  }
}

bootstrap_control_plane = "cp-01"
~~~

Save the settings in your local `terraform.tfvars`, then run `terraform plan` to preview the effect. Stable map keys keep Terraform's node addresses stable when you append nodes. Renaming a key or changing a node's network identity can replace that VM; review the plan before applying.

Before applying, make sure the storage path is accessible to Libvirt and the Ubuntu host has enough free disk space and memory for all configured VMs.

## Initialize and review

Run Terraform from the repository root:

~~~bash
terraform init
terraform fmt -recursive
terraform validate
terraform plan
~~~

Review the plan before applying. On a fresh deployment it should include the Libvirt pool and network, one shared ISO volume, one system disk and KVM domain per node map entry, Talos configuration for every node, exactly one control-plane bootstrap, a cluster health check, and a kubeconfig resource.

## Provision the cluster

If the Registry mirror is enabled in `terraform.tfvars`, complete the Registry setup and image-push steps before the full apply. After a full destroy, the Registry guide first recreates the Libvirt network so Docker can bind to the gateway. Confirm that the Registry is reachable and contains the installer and Kubernetes images before proceeding; Talos is configured with `skipFallback = true`.

Apply the reviewed plan:

~~~bash
terraform apply
~~~

Terraform performs the following sequence:

1. Creates the Talos Image Factory schematic and resolves the official ISO and installer URLs.
2. Downloads the ISO into `.cache` if it is not already cached, then uploads the cached file once into the Libvirt pool. Every VM attaches this shared ISO.
3. Creates one qcow2 system disk and KVM VM per node, with host CPU passthrough, serial consoles, stable MAC addresses, and boot order that falls back from the empty disk to the shared ISO.
4. Adds each node's DHCP reservation and starts the VMs at their calculated addresses.
5. Applies the control-plane configuration to all control planes and installs Talos to the configured disk.
6. Bootstraps Kubernetes exactly once on `bootstrap_control_plane`, then applies worker configurations. Other control planes and workers join the initialized cluster.
7. Waits for all configured control-plane and worker nodes to become healthy and retrieves the kubeconfig.

The first apply can take several minutes while the ISO and Kubernetes images are downloaded. Later applies reuse the local ISO cache. Unless the optional local registry mirror is enabled and populated, every node needs outbound access to the registries hosting its images.

## Start and stop the existing cluster without reprovisioning

Use the project helper to power the existing VMs on or off. It reads the domain names and Libvirt URI from Terraform outputs (or accepts the override environment variables shown by `--help`). It only calls `virsh`; it does not delete VM definitions, disks, Terraform state, or Kubernetes data:

~~~bash
./scripts/cluster.sh status
./scripts/cluster.sh down
./scripts/cluster.sh up
~~~

`down` asks workers to shut down first, then control planes, and waits up to 180 seconds for each VM. If a VM does not respond, retry or use the immediate power-off command:

~~~bash
./scripts/cluster.sh force-down
~~~

`force-down` uses `virsh destroy`, which is equivalent to cutting power to those VMs. It preserves their definitions and disks, but use it only when graceful shutdown is stuck because the guest does not get to flush pending writes.

`up` starts all control planes first and then workers. Talos and Kubernetes start from the existing system disks; Terraform does not reinstall Talos or run bootstrap again. Give the nodes a few minutes, then check them:

~~~bash
talosctl health
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get nodes -o wide
~~~

Do not use `terraform destroy` to pause the cluster; it removes the VM disks and cluster data. Avoid running `terraform plan` or `terraform apply` while the VMs are intentionally down: the Libvirt configuration declares them as running, and Terraform's Talos resources also need the nodes' APIs during refresh. Run Terraform operations after `./scripts/cluster.sh up` and the nodes have recovered.

If you intentionally run `terraform destroy`, Terraform removes the VM disks, network, and cluster data. Reapplying creates new nodes and bootstraps a new cluster; it is not a power-on operation. The local Docker Registry and its data under `ops/registry/runtime/` are separate from Terraform and remain on the host. When using the Registry mirror, recreate the Libvirt network and start the Registry before the full apply; see the Registry setup below.

## Optional OCI registry mirror

The bundled Registry is a local image store, not a pull-through cache. It does not fetch a missing image from Docker Hub, GHCR, Quay, or another upstream registry. You copy the image references that the nodes need into it once; Talos then asks this Registry for those images. This keeps future node joins from downloading mirrored images from public registries. The Ubuntu host still needs Internet access for Terraform's Image Factory requests and for an ISO that is not already in `.cache`. You can instead set `registry_mirror_endpoint` to another reachable HTTPS OCI registry; in that case, skip the local Docker Compose setup below and configure its CA and credentials as described above.

The Talos configuration mirrors the selected upstream hosts to the Registry endpoint. By default the endpoint is calculated from `network_cidr`, `gateway_host_offset`, and `registry_port`; an explicit `registry_mirror_endpoint` overrides it. Read the selected endpoint from Terraform instead of copying an IP into commands:

| Upstream host | Example source image | Mirror destination reference |
| --- | --- | --- |
| `factory.talos.dev` | `factory.talos.dev/metal-installer/<schematic>:<tag>` | `<registry_endpoint>/metal-installer/<schematic>:<tag>` |
| `ghcr.io` | `ghcr.io/siderolabs/kubelet:<tag>` | `<registry_endpoint>/siderolabs/kubelet:<tag>` |
| `registry.k8s.io` | `registry.k8s.io/kube-proxy:<tag>` | `<registry_endpoint>/kube-proxy:<tag>` |
| `docker.io` | `docker.io/library/nginx:alpine` | `<registry_endpoint>/library/nginx:alpine` |
| `quay.io` | `quay.io/<namespace>/<image>:<tag>` | `<registry_endpoint>/<namespace>/<image>:<tag>` |

Repository paths and tags remain the same after the upstream hostname is removed. Docker Hub's short names are normalized to their canonical paths; for example, `nginx:alpine` maps to `library/nginx:alpine`. These mirror entries cover the five listed registry hosts; other hosts need their own mirror entry. A Pod's `image:` and `imageID:` continue to show its canonical upstream name even when containerd downloads it from the local mirror.

### 1. Start Docker Registry on the Libvirt bridge

After a full `terraform destroy`, the virtual network no longer exists. Recreate only the network first so the Registry can bind to its gateway. This is a one-time network bootstrap step; because the Libvirt module depends on the cached ISO, Terraform may also resolve/download that ISO cache. It does not create the VMs or bootstrap Kubernetes:

If `registry_mirror_enabled = true` in `terraform.tfvars`, export the Registry username and password from `ops/registry/runtime/credentials.env` before running this targeted apply. If the CA has not been generated yet on a fresh checkout, leave the example setting `false` until the network and Registry are ready; then change it to `true` for the full cluster apply.

~~~bash
terraform init
terraform apply -target=module.libvirt.libvirt_network.this
~~~

Get the names and endpoint from the outputs and check that the network is active:

~~~bash
libvirt_uri="$(terraform output -raw libvirt_uri)"
network_name="$(terraform output -raw network_name)"
registry="$(terraform output -raw registry_endpoint)"
virsh -c "$libvirt_uri" net-info "$network_name"
~~~

Generate a local CA, a server certificate for the calculated gateway IP, a random Registry password, and the bcrypt `htpasswd` entry:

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
registry="$(terraform output -raw registry_endpoint)"
sudo install -d -m 0755 "/etc/docker/certs.d/$registry"
sudo install -m 0644 ops/registry/runtime/certs/ca.crt "/etc/docker/certs.d/$registry/ca.crt"
~~~

Start the service and check its status:

~~~bash
docker compose --env-file ops/registry/runtime/compose.env -f ops/registry/compose.yaml up -d --force-recreate
docker compose --env-file ops/registry/runtime/compose.env -f ops/registry/compose.yaml ps
~~~

Check that the HTTPS Registry API answers. An unauthenticated `401 Unauthorized` is expected because the service requires credentials:

~~~bash
registry="$(terraform output -raw registry_endpoint)"
curl --cacert ops/registry/runtime/certs/ca.crt -i "https://$registry/v2/"
~~~

Authenticate without placing the password in shell history:

~~~bash
source ops/registry/runtime/credentials.env
registry="$(terraform output -raw registry_endpoint)"
printf '%s' "$REGISTRY_PASSWORD" | docker login "$registry" --username "$REGISTRY_USERNAME" --password-stdin
~~~

The Registry persists image layers in `ops/registry/runtime/data`. Its CA private key, server private key, generated password, and `htpasswd` file are stored under `ops/registry/runtime/`; that entire directory is ignored by Git. Do not delete it if you want to keep the local images and registry identity. The Registry binds only to the Libvirt bridge address, so it is reachable by guests on that network and is not published on the host's LAN addresses.

### 2. Copy the already-downloaded node images into the Registry

The source images must already exist in the host Docker image store. The following command checks each source with `docker image inspect`, tags it with the selected Registry hostname while preserving its repository path, and pushes it. It does not run `docker pull` and fails immediately if a source image is missing. The login below is for the bundled private Registry; for another destination, use that Registry's Docker login flow if pushing requires authentication. The credentials Talos uses to pull are configured separately through Terraform.

The list below matches the current tested Talos `v1.14.7` and Kubernetes `1.37.0` setup. `installer_image` is read from Terraform so its Image Factory schematic ID stays in sync with the current configuration. Update the versioned entries when changing the Kubernetes/Talos component versions or CNI image:

If you opened a new terminal since the Registry login, authenticate there before pushing:

~~~bash
source ops/registry/runtime/credentials.env
registry="$(terraform output -raw registry_endpoint)"
printf '%s' "$REGISTRY_PASSWORD" | docker login "$registry" --username "$REGISTRY_USERNAME" --password-stdin
~~~

~~~bash
set -euo pipefail
registry="$(terraform output -raw registry_endpoint)"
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
    factory.talos.dev/*|ghcr.io/*|registry.k8s.io/*|docker.io/*|quay.io/*) ;;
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

The list above contains the Talos and Kubernetes images used by this lab. Add any Docker Hub or Quay images your workloads need to the `images` array using their fully qualified names, for example `docker.io/library/nginx:alpine` or `quay.io/<namespace>/<image>:<tag>`. The script only tags and pushes images already present in the host Docker store; it does not pull missing images. The destination keeps the repository path after removing the upstream hostname.

Successful `docker push` output includes a digest for each image. The local Registry stores these as repositories such as `metal-installer/<schematic>`, `siderolabs/flannel`, `coredns/coredns`, and `kube-proxy`. Host utility images such as `httpd:2`, `registry:3`, `nginx:alpine`, or unrelated application images are not part of this node image set unless a workload needs them.

The endpoint is derived from the configured network gateway and Registry port. If you change the subnet or gateway offset, rerun the bootstrap script. It stops if the existing certificate does not include the new gateway IP; rotate the certificate, update Docker's trust directory, and reconfigure Talos with the new CA before using the new endpoint. The script writes the Compose bind address and port to the ignored `ops/registry/runtime/compose.env` file.

### 3. Configure every Talos node to use the Registry

The root Terraform module reads the CA from `ops/registry/runtime/certs/ca.crt`. Set `registry_mirror_enabled = true` in `terraform.tfvars`, then supply the generated Registry credentials as environment variables so they are not written into that file:

~~~bash
source ops/registry/runtime/credentials.env
export TF_VAR_registry_username="$REGISTRY_USERNAME"
export TF_VAR_registry_password="$REGISTRY_PASSWORD"
test -s ops/registry/runtime/certs/ca.crt
terraform plan
~~~

Review the plan, then apply the reviewed configuration:

~~~bash
terraform apply
~~~

Terraform creates a `machine.registries.mirrors` entry for every host in `registry_mirror_sources`. It adds TLS CA and Basic Auth settings only when you provide them. The current configuration sets `skipFallback = true`: a missing image at the configured destination fails instead of being silently downloaded from its public source. Enabling or changing the mirror applies Talos machine configuration to every configured node; mirror-only changes do not recreate the VMs, restart containerd manually, or run Kubernetes bootstrap again. Keep any configured credentials available to every `terraform plan` and `terraform apply` that refreshes this configuration. If you also change registry authentication, account for the Talos v1.14 reboot requirement documented above.

Terraform state contains generated Talos machine configuration and can contain Registry credentials. Keep state files private and out of Git. Never commit `terraform.tfstate`, `.terraform/`, local `terraform.tfvars`, `ops/registry/runtime/`, `kubeconfig.yaml`, or `talosconfig.yaml`.

### 4. Prove pulls are served by the local Registry

First verify direct node-to-Registry TLS and authentication by pulling a local reference. Write the generated client configs if you have not already done so:

~~~bash
terraform output -raw kubeconfig > kubeconfig.yaml
terraform output -raw talosconfig > talosconfig.yaml
chmod 600 kubeconfig.yaml talosconfig.yaml
export TALOSCONFIG="$PWD/talosconfig.yaml"
control_plane_ip="$(terraform output -raw node_ip)"
registry="$(terraform output -raw registry_endpoint)"
talosctl -n "$control_plane_ip" image pull "$registry/pause:3.10.2" --namespace cri
talosctl -n "$control_plane_ip" image list --namespace cri | grep -F "$registry/pause"
~~~

Then test the actual upstream mirror mapping from a worker. This check requires at least one entry in `workers`; it targets the first worker name in sorted order. `Always` makes kubelet resolve the manifest on every start even if the image layers are already cached. The Pod still declares the upstream `registry.k8s.io` reference; containerd should request its manifest from the local Registry:

~~~bash
worker_name="$(terraform output -raw worker_name)"
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl run registry-mirror-check \\
  --image=registry.k8s.io/pause:3.10.2 \\
  --image-pull-policy=Always \\
  --restart=Never \\
  --overrides="{\"spec\":{\"nodeName\":\"$worker_name\"}}"
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl wait --for=condition=Ready pod/registry-mirror-check --timeout=120s
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get pod registry-mirror-check -o wide
~~~

While the test runs, inspect the Registry access logs on the host:

~~~bash
docker compose --env-file ops/registry/runtime/compose.env -f ops/registry/compose.yaml logs --since=10m registry | grep -E 'pause|/v2/'
~~~

Look for a manifest request for `/v2/pause/manifests/3.10.2` during the test. That request in the local Registry log proves the worker used the mirror. `kubectl get pod -o yaml` and `imageID` normally continue to show `registry.k8s.io/pause:3.10.2`; Kubernetes retains the canonical image reference and does not report which mirror endpoint served it. Remove the test Pod afterward:

~~~bash
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl delete pod registry-mirror-check
~~~

The mirror covers the five configured upstream hosts. Other hosts need their own Talos mirror entry and must be seeded in the local Registry before deploying workloads from them.

## Node roles, bootstrap, and scaling

On an empty deployment, Terraform applies configuration to every control plane, bootstraps etcd exactly once on `bootstrap_control_plane`, and then applies worker configuration. All nodes use the same Talos machine secrets, cluster API endpoint, Pod CIDRs, Service CIDRs, and DNS domain.

After the full apply, inspect the node maps and cluster:

~~~bash
terraform output control_plane_nodes
terraform output worker_nodes
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get nodes -o wide
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get pods -A -o wide
terraform output -json node_ips | python3 -c 'import json, sys; print("\n".join(json.load(sys.stdin).values()))' | while read -r node_ip; do
  talosctl -n "$node_ip" health
done
~~~

All Kubernetes nodes should become `Ready`. Append entries to `workers` to add workers. Adding control planes requires an odd final count and a stable `cluster_api_endpoint` reachable by every node. The selected bootstrap node must remain in the `control_planes` map and stay selected for the cluster's lifetime.

Terraform does not drain workloads or remove etcd members for you. Before removing a worker, drain it from Kubernetes. Before removing a control plane, follow Talos' etcd member-removal procedure, then update the map while keeping an odd control-plane count. Treat `cluster_domain`, `pod_subnets`, and `service_subnets` as cluster-creation settings; changing them on an initialized cluster needs a planned Kubernetes network migration.

### Migrating the existing two-node Terraform state

The refactor includes `moved` blocks for the current local node keys `master01` and `worker01`. Keep those map keys unchanged for the first plan so Terraform can map the existing VM, disk, Talos-apply, and DHCP state into the new per-node addresses. If your old state used different names, adjust the destination keys in the `moved` blocks to match that deployment before planning. Review the plan carefully: it should report state moves and configuration updates, not destruction and recreation of the existing VMs, disks, or network. Do not apply if it proposes destroying those resources.

## Retrieve credentials and verify the cluster

After apply completes, write the generated client configurations to local files:

~~~bash
terraform output control_plane_nodes
terraform output worker_nodes
terraform output node_ips
terraform output -raw installer_image
terraform output -raw kubeconfig > kubeconfig.yaml
terraform output -raw talosconfig > talosconfig.yaml
chmod 600 kubeconfig.yaml talosconfig.yaml
~~~

Inspect Kubernetes with kubectl:

~~~bash
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get nodes -o wide
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get pods -A -o wide
control_plane_name="$(terraform output -raw control_plane_name)"
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get node "$control_plane_name" -o jsonpath='{.spec.taints}'
~~~

All configured nodes should become `Ready`. The control-plane taint check should return no taints. For multiple control planes, check each name in `control_plane_names`.

`node_ip` and `control_plane_name` remain compatibility outputs for the selected bootstrap node. `worker_node_ip` and `worker_name` point to the first worker in sorted order; use the map outputs for deployments with multiple nodes.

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
libvirt_uri="$(terraform output -raw libvirt_uri)"
control_plane_name="$(terraform output -raw control_plane_name)"
sudo virsh -c "$libvirt_uri" domblklist "$control_plane_name"
storage_path="$(terraform output -raw storage_pool_path)"
sudo stat -c '%U:%G %a %n' "$storage_path"/*
sudo journalctl -k --since '15 minutes ago' | grep -i apparmor
~~~

Set qemu_uid and qemu_gid to the account IDs reported by the host. Check the kernel log for a file-access denial that names the VM disk or ISO. An AppArmor audit entry with operation=ptrace and peer=vscode describes a denied process-inspection request; by itself, it does not show that QEMU was denied access to the disk. Do not solve a file-access problem by disabling AppArmor or making the storage directory world-writable.

### Terraform times out waiting for the node IP

Check that the domain exists and is running, that its interface is attached to the expected network, and that the DHCP reservation matches its MAC address:

~~~bash
libvirt_uri="$(terraform output -raw libvirt_uri)"
control_plane_name="$(terraform output -raw control_plane_name)"
network_name="$(terraform output -raw network_name)"
virsh -c "$libvirt_uri" list --all
virsh -c "$libvirt_uri" domstate "$control_plane_name"
virsh -c "$libvirt_uri" domiflist "$control_plane_name"
virsh -c "$libvirt_uri" net-info "$network_name"
virsh -c "$libvirt_uri" net-dumpxml "$network_name"
virsh -c "$libvirt_uri" net-dhcp-leases "$network_name"
~~~

The domains use serial consoles rather than graphical displays:

~~~bash
libvirt_uri="$(terraform output -raw libvirt_uri)"
control_plane_name="$(terraform output -raw control_plane_name)"
worker_name="$(terraform output -raw worker_name)"
virsh -c "$libvirt_uri" console "$control_plane_name"
virsh -c "$libvirt_uri" console "$worker_name"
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
libvirt_uri="$(terraform output -raw libvirt_uri)"
storage_pool_name="$(terraform output -raw storage_pool_name)"
storage_path="$(terraform output -raw storage_pool_path)"
control_plane_name="$(terraform output -raw control_plane_name)"
sudo virsh -c "$libvirt_uri" vol-info "${control_plane_name}-system.qcow2" --pool "$storage_pool_name"
sudo qemu-img info "$storage_path/${control_plane_name}-system.qcow2"
~~~

The sample control-plane virtual capacity is 80 GiB; the sample worker disk is 40 GiB. Both formats should be qcow2. A volume only a few KiB in size cannot hold Talos partitions. The module calculates capacity in bytes and explicitly declares qcow2. Replacing the control-plane disk deletes the installation and cluster data; replacing the worker disk removes that node's local state. Inspect `terraform plan` before applying either replacement.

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

This removes all VMs and their system disks and DHCP reservations, the Libvirt ISO volume, NAT network, and storage pool. The local `.cache` copy of the ISO remains. Kubernetes and worker-local data will be lost.

## References

- [Talos Terraform provider](https://registry.terraform.io/providers/siderolabs/talos/0.12.0)
- [Libvirt Terraform provider](https://registry.terraform.io/providers/dmacvicar/libvirt/0.9.9)
- [Talos Image Factory](https://factory.talos.dev/)
- [Talos documentation](https://docs.siderolabs.com/talos/)
- [Talos v1.14 machine configuration reference](https://docs.siderolabs.com/talos/v1.14/reference/configuration/v1alpha1/config)
- [Talos v1.14 registry authentication configuration](https://pkg.go.dev/github.com/siderolabs/talos/pkg/machinery@v1.14.6/config/types/v1alpha1#RegistryConfig)
- [containerd registry host configuration](https://github.com/containerd/containerd/blob/main/docs/hosts.md)
- [CNCF Distribution deployment guide](https://distribution.github.io/distribution/about/deploying/)
- [Docker Engine installation on Ubuntu](https://docs.docker.com/engine/install/ubuntu/)
- [Kubernetes image pull policy](https://kubernetes.io/docs/concepts/containers/images/#image-pull-policy)
- [Terraform installation](https://developer.hashicorp.com/terraform/install)
