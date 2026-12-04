# Talos Linux Kubernetes on KVM/libvirt with Terraform

Terraform configuration for provisioning Talos Linux Kubernetes infrastructure on an Ubuntu host using KVM and Libvirt. The included topology has one schedulable control-plane node and one worker. Names, versions, network addresses, VM sizing, storage, and Registry settings are explicit inputs in `terraform.tfvars`.

The configuration uses the official Talos Terraform provider and the Libvirt provider. It does not use VMware, VirtualBox, or Vagrant.

## Current deployment

The example configuration creates two Talos VMs on the same private Libvirt network. Its sample names are `talos-lab` and `talos-lab-worker`, with addresses `192.168.150.10` and `192.168.150.11`. The control-plane node remains schedulable for workloads. Change these values in `terraform.tfvars`; the Terraform configuration derives node IPs from the network CIDR and host offsets. The control-plane scheduling taint is removed in the generated configuration.

This is a lab and learning setup, not a highly available production cluster. It has only one control-plane/etcd member; the worker does not provide control-plane redundancy. The VMs use a private Libvirt NAT network, so their APIs and workloads are not exposed directly to the LAN. Talos has no SSH shell; use `talosctl` for the Talos API and `kubectl` for Kubernetes.

## What Terraform manages

- A Talos Image Factory schematic with serial boot logging enabled.
- A Talos ISO download cache under the project-local .cache directory.
- A Libvirt storage pool and private NAT network with stable DHCP reservations for both nodes.
- Configurable control-plane and worker disks and two headless KVM virtual machines.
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
    NET --> CP[Talos control plane<br/>address from terraform.tfvars]
    NET --> WK[Talos worker<br/>address from terraform.tfvars]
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

`variables.tf` declares the inputs Terraform accepts. The required deployment inputs have no `default`, so Terraform cannot silently choose names, addresses, VM sizes, or versions. `terraform.tfvars` supplies the values for your machine. The example file is a template; copy it once and edit the local copy:

~~~bash
cp -n terraform.tfvars.example terraform.tfvars
~~~

The example values reproduce the two-node lab described here. These are sample values, not Terraform defaults. The real local `terraform.tfvars` is ignored by Git.

| Group | Required variables | What they control |
| --- | --- | --- |
| Identity and versions | `cluster_name`, `control_plane_name`, `worker_name`, `talos_version`, `talos_platform`, `kubernetes_version` | Kubernetes cluster name, both VM/Talos hostnames, and pinned image/software versions. |
| Libvirt and storage | `libvirt_uri`, `storage_pool_name`, `storage_pool_path`, `network_name` | Which Libvirt connection, storage pool, host directory, and virtual network Terraform manages. |
| Network plan | `network_cidr`, `gateway_host_offset`, `control_plane_host_offset`, `worker_host_offset`, `dhcp_start_host_offset`, `dhcp_end_host_offset` | One subnet plus host offsets. Terraform calculates each IPv4 address with `cidrhost`; node reservations must be outside the DHCP range. |
| Node identity | `control_plane_vm_mac_address`, `worker_vm_mac_address` | Stable virtual NIC MACs used by Libvirt's DHCP reservations. |
| Host file access | `qemu_uid`, `qemu_gid` | Numeric UID and GID that must own VM disks and the shared ISO so QEMU can read them. Read these from the Ubuntu host. |
| Control-plane capacity | `control_plane_vcpu`, `control_plane_memory_mib`, `control_plane_system_disk_gib` | Control-plane VM CPU, RAM in MiB, and persistent disk size in GiB. |
| Worker capacity | `worker_vcpu`, `worker_memory_mib`, `worker_system_disk_gib` | Worker VM CPU, RAM in MiB, and persistent disk size in GiB. |
| Install media | `talos_install_disk` | Guest block device where Talos installs, such as `/dev/vda`. |
| Optional image mirror | `registry_mirror_enabled`, `registry_port`, `registry_ca_file` | Whether Talos routes its supported upstream registries through the local Registry, its port, and the CA file path. |

When `registry_mirror_enabled = true`, also provide `TF_VAR_registry_username` and `TF_VAR_registry_password` in the shell that runs Terraform. The credentials are optional when the mirror is disabled and are deliberately not stored in `terraform.tfvars`.

For example, the address settings below produce gateway `192.168.150.1`, control-plane `192.168.150.10`, and worker `192.168.150.11` from the sample CIDR. If you change `network_cidr`, choose valid, non-overlapping offsets for the gateway, both nodes, and DHCP range. The input validations reject common conflicts and invalid sizes.

The input flow is: a `variable` block declares and validates an input; `terraform.tfvars` assigns a value to that input; root `main.tf` reads it as `var.name`; module arguments pass it into the relevant module; resources and data sources use it. Outputs expose calculated values such as node IPs and the Registry endpoint. For example, `control_plane_name = "cp-01"` in `terraform.tfvars` becomes `var.control_plane_name`, then the Libvirt domain name and Talos DHCP hostname.

Terraform automatically loads `terraform.tfvars`, so ordinary commands need no `-var-file` option:

~~~hcl
control_plane_name = "cp-01"
worker_name        = "worker-01"
~~~

Save those lines in your local `terraform.tfvars`, then run `terraform plan` to preview the effect. Names and addresses are part of resource identity; with existing infrastructure, changing them can replace VMs or networking. Review the plan before applying.

Before applying, make sure the storage path is accessible to Libvirt and the Ubuntu host has enough free disk space and memory for both VMs.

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

If the Registry mirror is enabled in `terraform.tfvars`, complete the Registry setup and image-push steps before the full apply. After a full destroy, the Registry guide first recreates the Libvirt network so Docker can bind to the gateway. Confirm that the Registry is reachable and contains the installer and Kubernetes images before proceeding; Talos is configured with `skipFallback = true`.

Apply the reviewed plan:

~~~bash
terraform apply
~~~

Terraform performs the following sequence:

1. Creates the Talos Image Factory schematic and resolves the official ISO and installer URLs.
2. Downloads the ISO into `.cache` if it is not already cached, then uploads the cached file once into the Libvirt pool. Both VMs attach this ISO.
3. Creates separate qcow2 system disks and KVM VMs with host CPU passthrough, serial consoles, stable MAC addresses, and boot order that falls back from each empty disk to the shared ISO.
4. Starts both VMs and reserves the calculated control-plane and worker addresses.
5. Applies the control-plane configuration and installs Talos to `/dev/vda`.
6. Bootstraps Kubernetes on the control plane, then applies the worker configuration. The worker joins the existing cluster; it is not bootstrapped separately.
7. Waits for control-plane health and retrieves the kubeconfig.

The first apply can take several minutes while the ISO and Kubernetes images are downloaded. Later applies reuse the local ISO cache. Unless the optional local registry mirror is enabled and populated, both nodes need outbound access to the registries hosting their images.

## Start and stop the existing cluster without reprovisioning

Use the project helper to power the existing VMs on or off. It reads the domain names and Libvirt URI from Terraform outputs (or accepts the override environment variables shown by `--help`). It only calls `virsh`; it does not delete VM definitions, disks, Terraform state, or Kubernetes data:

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

Do not use `terraform destroy` to pause the cluster; it removes the VM disks and cluster data. Avoid running `terraform plan` or `terraform apply` while the VMs are intentionally down: the Libvirt configuration declares them as running, and Terraform's Talos resources also need the nodes' APIs during refresh. Run Terraform operations after `./scripts/cluster.sh up` and the nodes have recovered.

If you intentionally run `terraform destroy`, Terraform removes the VM disks, network, and cluster data. Reapplying creates new nodes and bootstraps a new cluster; it is not a power-on operation. The local Docker Registry and its data under `ops/registry/runtime/` are separate from Terraform and remain on the host. When using the Registry mirror, recreate the Libvirt network and start the Registry before the full apply; see the Registry setup below.

## Optional local OCI registry mirror

The optional Registry is a local image store, not a pull-through cache. It does not fetch a missing image from Docker Hub, GHCR, or another upstream registry. You copy the image references that the nodes need into it once; Talos then asks this Registry for those images. This keeps future node joins from downloading mirrored images from public registries. The Ubuntu host still needs Internet access for Terraform's Image Factory requests and for an ISO that is not already in `.cache`.

The Talos configuration mirrors these upstream registry hosts to the Registry endpoint calculated from `network_cidr`, `gateway_host_offset`, and `registry_port`. Read the current endpoint from Terraform instead of copying an IP into commands:

| Upstream host | Example source image | Local Registry reference |
| --- | --- | --- |
| `factory.talos.dev` | `factory.talos.dev/metal-installer/<schematic>:<tag>` | `<registry_endpoint>/metal-installer/<schematic>:<tag>` |
| `ghcr.io` | `ghcr.io/siderolabs/kubelet:<tag>` | `<registry_endpoint>/siderolabs/kubelet:<tag>` |
| `registry.k8s.io` | `registry.k8s.io/kube-proxy:<tag>` | `<registry_endpoint>/kube-proxy:<tag>` |

Repository paths and tags remain the same after the upstream hostname is removed. `docker.io` and other registry hosts are not mirrored by the current Talos configuration. A Pod's `image:` and `imageID:` continue to show its canonical upstream name even when containerd downloads it from the local mirror.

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

The source images must already exist in the host Docker image store. The following command checks each source with `docker image inspect`, tags it with the local Registry hostname while preserving its repository path, and pushes it. It does not run `docker pull` and fails immediately if a source image is missing.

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

The endpoint is derived from the configured network gateway and Registry port. If you change the subnet or gateway offset, rerun the bootstrap script. It stops if the existing certificate does not include the new gateway IP; rotate the certificate, update Docker's trust directory, and reconfigure Talos with the new CA before using the new endpoint. The script writes the Compose bind address and port to the ignored `ops/registry/runtime/compose.env` file.

### 3. Configure both Talos nodes to use the Registry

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

Terraform adds `machine.registries.mirrors` entries for `factory.talos.dev`, `ghcr.io`, and `registry.k8s.io`, plus the TLS CA and Basic Auth settings for the local endpoint. The current configuration sets `skipFallback = true`: a missing image in the local Registry fails instead of being silently downloaded from its public source. Enabling or changing the mirror applies Talos machine configuration to both nodes; it does not recreate the VMs or run Kubernetes bootstrap again. Keep the environment variables available to every `terraform plan` and `terraform apply` that refreshes this configuration.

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

Then test the actual upstream mirror mapping from the worker. `Always` makes kubelet resolve the manifest on every start even if the image layers are already cached. The Pod still declares the upstream `registry.k8s.io` reference; containerd should request its manifest from the local Registry:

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

The mirror only covers the three configured upstream hosts. For a workload from `docker.io` or another host, either use a reference already hosted at the local Registry or add a matching Talos mirror and seed its image before deploying it.

## Worker join behavior

This configuration declares one control-plane VM and one worker VM. On an empty deployment, Terraform creates both, applies the control-plane configuration, bootstraps Kubernetes exactly once on the control plane, and then applies the worker configuration using the same cluster secrets and API endpoint. The worker joins as a worker; it is never bootstrapped as a second control plane.

After the full apply, check the nodes and Talos health using the addresses Terraform calculated:

~~~bash
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get nodes -o wide
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get pods -A -o wide
worker_ip="$(terraform output -raw worker_node_ip)"
talosctl -n "$worker_ip" health
~~~

Both Kubernetes nodes should become `Ready`. This configuration has one etcd/control-plane member and is not highly available. It currently declares one worker; adding further workers requires extending the Terraform module and DHCP reservation model.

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
control_plane_name="$(terraform output -raw control_plane_name)"
KUBECONFIG="$PWD/kubeconfig.yaml" kubectl get node "$control_plane_name" -o jsonpath='{.spec.taints}'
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
