# Talos Linux Kubernetes on KVM/libvirt with Terraform

Terraform configuration for provisioning Talos Linux Kubernetes infrastructure on a Linux host using KVM and Libvirt. Ubuntu is the documented host example; the Libvirt and QEMU account details are configurable for other Linux distributions. Node names and per-node settings are defined in maps, so a deployment can contain one or more control-plane nodes and any number of workers. Cluster network CIDRs and the Kubernetes DNS domain are configurable in `terraform.tfvars`.

The configuration uses the official Talos Terraform provider and the Libvirt provider. It does not use VMware, VirtualBox, or Vagrant.

## Current deployment

The example configuration creates one control plane and one worker on a private Libvirt network. Their sample names are `talos-lab` and `talos-lab-worker`; addresses are calculated from each node's host offset in `network_cidr`. For backward compatibility, control-plane scheduling is enabled by default; set `allow_scheduling_on_control_planes = false` for an HA profile with dedicated workers. The selected `bootstrap_control_plane` is the only node Terraform bootstraps; the other control planes and workers join that cluster.

For etcd quorum, use one control plane or an odd count such as three or five. For an HA test profile, set `haproxy_enabled = true`; Terraform derives the Kubernetes API endpoint from the HAProxy bind address and port, and `scripts/haproxy.sh` runs the generated TCP load balancer in Docker Compose. Alternatively, set `cluster_api_endpoint` to an externally managed load balancer URL and leave `haproxy_enabled = false`. The sample one-control-plane topology is a lab setup without control-plane redundancy. A three-control-plane cluster on one Libvirt host can test Kubernetes control-plane failover, but the physical host, local storage, and local HAProxy remain single points of failure. For host-level production resilience, distribute nodes and load-balancer services across independent hosts and failure domains. The VMs use a private Libvirt NAT network, so their APIs and workloads are not exposed directly to the LAN. Talos has no SSH shell; use `talosctl` for the Talos API and `kubectl` for Kubernetes.

## What Terraform manages

- A Talos Image Factory schematic with serial boot logging enabled.
- A Talos ISO download cache under the project-local .cache directory.
- A Libvirt storage pool and private NAT network with stable DHCP reservations for every node.
- Per-node qcow2 disks and headless KVM virtual machines from the `control_planes` and `workers` maps.
- Shared Talos machine secrets and generated role-specific configuration for every node.
- Talos installation on all nodes, one-time Kubernetes bootstrap on the selected control plane, cluster health checks, and kubeconfig retrieval.

The ISO cache is outside the Libvirt pool. `./terraform.sh destroy` removes all VMs and their Libvirt volumes but keeps the cached ISO for the next apply.

## Architecture

~~~mermaid
flowchart LR
    TF[Terraform CLI] --> LP[Libvirt provider]
    TF --> TP[Talos provider]
    LP --> HOST[Linux host: KVM and Libvirt]
    HOST --> NET[Private NAT network]
    NET --> CP[Talos control planes<br/>one or more]
    NET --> WK[Talos workers<br/>zero or more]
    CP --> K8S[Kubernetes control plane and etcd]
    CP --> WORKLOADS[Schedulable workloads]
    WK --> WORKLOADS
    TP --> API[Talos APIs on all nodes]
    HOST --> LB[Optional Docker Compose HAProxy]
    LB --> K8S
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
| terraform.sh | Loads local Registry credentials for Terraform commands and writes Talos/Kubernetes client config files after apply. |
| scripts/cache-talos-iso.sh | Downloads and reuses the project-local Talos ISO cache. |
| scripts/cluster.sh | Starts, gracefully stops, force-stops, or reports the existing cluster VMs without provisioning them. |
| scripts/manage-libvirt-dhcp-host.sh | Adds or removes a node DHCP reservation without restarting the active network. |
| scripts/haproxy.sh | Renders, validates, starts, stops, and inspects the optional Docker Compose HAProxy service. |
| ops/haproxy/compose.yaml | Runs HAProxy with Linux host networking, independent of the host distribution's package manager. |
| terraform.tfvars.ha.example | Complete three-control-plane HA test profile with separate network and resource names. |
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

- A Linux x86_64 host supported by KVM, QEMU, and Libvirt. Ubuntu 22.04 or newer is the documented example; package installation and QEMU UID/GID values vary by distribution.
- Hardware virtualization enabled in firmware and visible to Ubuntu as vmx or svm.
- KVM available through /dev/kvm.
- Libvirt system connection available through qemu:///system.
- Terraform 1.11 or newer.
- curl, virsh, and kubectl. kubectl is used for post-deployment checks.
- Docker Engine and the Docker Compose plugin if you want to run the optional local registry.
- Docker Engine and Docker Compose v2 if you enable the optional HAProxy container. HAProxy runs from its container image, so no Ubuntu-specific HAProxy package is needed.
- A connected setup is needed to initialize missing Terraform providers and create the Talos Image Factory schematic. The ISO download itself is cached in `.cache`; the cache does not replace the schematic entry in Terraform State. See [Offline operation](#offline-operation-and-time-synchronization) for the exact limits and preparation steps.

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

## Offline operation and time synchronization

Offline operation has separate host, Terraform, image, and Talos requirements. In particular, the local ISO cache alone does **not** make a fresh apply after `./terraform.sh destroy` fully offline: destroy removes the Image Factory schematic from Terraform State, so a later fresh apply must create that schematic through `factory.talos.dev`. The cached ISO avoids downloading the ISO again once Terraform can resolve its URL. Keep network access for a fresh schematic creation, or preserve the relevant Terraform State; this project does not currently reconstruct a missing schematic from the ISO cache alone.

For a disconnected node network, prepare these items before disconnecting:

1. Install Terraform providers and host packages while connected. Keep `.terraform/`, `.terraform.lock.hcl`, and the initialized Terraform workspace available.
2. Ensure `.cache/talos-*.iso` contains the required non-empty ISO and keep the same Terraform State when doing later applies.
3. Keep the local Registry populated with every exact image path the Talos installer and Kubernetes components need. With `registry_mirror_enabled = true`, `skipFallback` is enabled: a missing image fails instead of falling back to the public registry. Keep the Registry CA and credentials file available.
4. Ensure the configured HAProxy container image is already present in the local Docker image store, or make it available from a reachable local source.
5. Provide NTP to the Talos network. etcd waits for time synchronization; a DNS failure that prevents resolving `time.cloudflare.com` can leave etcd in `Preparing` and Terraform waiting at bootstrap. With Internet access, `ntp_servers = ["time.cloudflare.com"]` works when the VMs have working DNS and outbound NTP (UDP/123). Offline, set it to the IP of a local NTP server reachable from every VM; a hostname will not work without DNS.
6. If other Talos settings use DNS names, provide a working DNS resolver too. The Libvirt gateway address is not automatically a working DNS or NTP service just because it is the gateway.

### Serve NTP from the Ubuntu Libvirt host

One lab option is to serve NTP from the host's Libvirt bridge address. The host clock must itself be accurate; while connected, let chrony synchronize upstream before disconnecting. Install chrony:

~~~bash
sudo apt update
sudo apt install -y chrony
~~~

Add the Libvirt subnet to `/etc/chrony/chrony.conf` (use the actual `network_cidr`):

~~~conf
allow 192.168.150.0/24
~~~

For an isolated lab that must continue serving the host's last-known clock without upstream sources, add `local stratum 10` as well. This does not make the host clock authoritative; it only allows chrony to serve that local clock. Permit UDP/123 from the Libvirt subnet if a host firewall is enabled, then restart and inspect chrony:

~~~bash
sudo systemctl enable --now chrony
sudo systemctl restart chrony
chronyc tracking
chronyc sources -v
~~~

If the host is configured to serve NTP on the Libvirt bridge, set its address in `terraform.tfvars`:

~~~hcl
ntp_servers = ["192.168.150.1"]
~~~

Use the gateway address only if chrony is actually listening and reachable there. Otherwise set the IP of a different NTP server accessible to the VMs. The Talos machine configuration explicitly receives this list through `machine.time.servers`. For normal Internet-connected operation, use `ntp_servers = ["time.cloudflare.com"]` instead and ensure DNS works from the Talos network.

### Local credentials and Terraform helper

The root `terraform.sh` helper reads `ops/registry/runtime/credentials.env` automatically when present, exports its Registry username/password to Terraform, and never prints them. Use it instead of manually sourcing the credentials file and exporting `TF_VAR_registry_*`:

~~~bash
./terraform.sh init
./terraform.sh plan
./terraform.sh apply
~~~

After a successful full apply, it also writes `kubeconfig.yaml` and `talosconfig.yaml` with file mode `600`. Targeted applies that do not yet have both outputs skip this step. The helper also accepts ordinary Terraform arguments, such as `./terraform.sh apply -target=module.libvirt.libvirt_network.this`. If using a different credentials file, set `REGISTRY_ENV_FILE` when invoking the helper. Do not use `sudo` with the helper; it must run as the account that owns the Terraform state and can access Libvirt and Docker.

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
| Cluster identity | `cluster_name`, `cluster_domain`, `bootstrap_control_plane`; optional `cluster_api_endpoint` | Kubernetes cluster name, DNS domain, and the one node that initializes etcd. For multiple control planes, either enable local HAProxy or set the API URL to an externally managed stable endpoint. |
| API load balancer | `haproxy_enabled`, `haproxy_bind_address`, `haproxy_port`, `haproxy_balance_algorithm`, `haproxy_image` | Optionally generate and run a local HAProxy TCP frontend from the configured control-plane nodes. A null bind address selects the Libvirt network gateway. |
| Node inventory | `control_planes`, `workers` | Maps keyed by each VM's stable hostname. Every entry defines its network host offset, MAC address, vCPU, memory, and system disk. |
| Scheduling policy | `allow_scheduling_on_control_planes` | Allows workloads on control-plane nodes when true. The HA example sets it to false so workloads use workers. |
| Kubernetes networks | `pod_subnets`, `service_subnets` | Pod and Service CIDR lists written to each Talos node's `KubeNetworkConfig`. Choose them before the first bootstrap. |
| Time synchronization | `ntp_servers` | NTP server IPs or resolvable DNS names applied to every Talos node. Use an Internet NTP name when online or a reachable local IP when offline; etcd waits for time synchronization. |
| Versions and image cache | `talos_version`, `talos_platform`, `kubernetes_version` | Select the Talos release and platform. Terraform reuses the Image Factory schematic in the current State and the downloaded ISO in `.cache` on later applies. |
| Libvirt and storage | `libvirt_uri`, `storage_pool_name`, `storage_pool_path`, `network_name` | Which Libvirt connection, storage pool, host directory, and virtual network Terraform manages. |
| Network plan | `network_cidr`, `gateway_host_offset`, `dhcp_start_host_offset`, `dhcp_end_host_offset`, plus each node's `host_offset` | One IPv4 subnet. Terraform calculates the gateway and node IPs with `cidrhost`; every node address must be unique and outside the dynamic DHCP range. |
| Host file access | `qemu_uid`, `qemu_gid` | Numeric UID and GID that must own VM disks and the shared ISO so QEMU can read them. Read these from the Libvirt host; account names and IDs vary by distribution. |
| Install media | `talos_install_disk` | Guest block device where Talos installs, such as `/dev/vda`. |
| Optional image mirror | `registry_mirror_enabled`, `registry_mirror_sources`, `registry_mirror_endpoint`, `registry_port`, `registry_ca_file` | Whether to enable mirroring, which upstream hosts to redirect, the optional destination endpoint, the local default port, and an optional custom CA file. |

When `registry_mirror_endpoint = null`, Terraform uses the Libvirt gateway and `registry_port`, which is convenient for the bundled local Registry. Set `registry_mirror_endpoint` to a hostname or IPv4 address, with an optional port and no `https://`, to use another reachable HTTPS OCI registry. The `registry_ca_file` is optional: set it when the endpoint uses a private or custom CA; leave it null for a publicly trusted certificate. For an authenticated destination, keep both credentials in `ops/registry/runtime/credentials.env`; `./terraform.sh` loads them. For a public destination, leave credentials unset. Credentials are deliberately not stored in `terraform.tfvars`.

For a public registry endpoint with a publicly trusted TLS certificate, the essential settings are:

~~~hcl
registry_mirror_enabled  = true
registry_mirror_endpoint = "mirror.example.net"
registry_ca_file         = null
~~~

For a private endpoint with a custom CA and authentication, set the endpoint and CA path in `terraform.tfvars`. Store the credentials in the ignored `ops/registry/runtime/credentials.env` file created by `ops/registry/bootstrap.sh`; run Terraform through `./terraform.sh` and it will load the `TF_VAR_` values automatically. There is no need to run `source` or export them manually.

~~~hcl
registry_mirror_enabled  = true
registry_mirror_endpoint = "registry.internal.example:5443"
registry_ca_file         = "path/to/private-registry-ca.crt"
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

After changing the set, review `./terraform.sh plan` and apply it with `./terraform.sh apply` to update the Talos machine configuration on every configured node. Talos generates the matching CRI registry settings, and containerd reads registry host configuration updates without a manual containerd restart or node reboot. This changes where a pull is sent; it does not copy or cache images. The destination must be reachable from every Talos node and already contain the requested repository paths because the bundled Registry is not a pull-through proxy. Credential changes are a separate case: Talos v1.14 documents that updated registry authentication may require a node reboot before CRI uses it.

Each node map key becomes the Libvirt domain name and Talos/Kubernetes hostname. For example, the map key `cp-02` identifies one control-plane VM; its `host_offset` selects its IP, while its `mac_address` and capacity values describe that VM. Add or remove map entries to change the node inventory. Use unique MAC addresses and offsets, and keep every node address outside the gateway and DHCP range.

`cluster_name` and `cluster_domain` are different settings: the first identifies the Kubernetes cluster, and the second is the DNS suffix for Kubernetes Services. `pod_subnets` and `service_subnets` are separate CIDR lists. They must not overlap each other or the Libvirt node network. These settings are shared by all nodes and should be selected before bootstrap; changing them on a running cluster is a Kubernetes network migration, not a routine VM update.

For three control planes, add two more entries. You can either use this project's local HAProxy service, or point `cluster_api_endpoint` at an externally managed stable endpoint. Each control-plane entry has its own offset, MAC, and VM sizing:

~~~hcl
control_planes = {
  "cp-01" = { host_offset = 10, mac_address = "52:54:00:15:00:10", vcpu = 4, memory_mib = 8192, system_disk_gib = 80 }
  "cp-02" = { host_offset = 12, mac_address = "52:54:00:15:00:12", vcpu = 4, memory_mib = 8192, system_disk_gib = 80 }
  "cp-03" = { host_offset = 13, mac_address = "52:54:00:15:00:13", vcpu = 4, memory_mib = 8192, system_disk_gib = 80 }
}

bootstrap_control_plane = "cp-01"
cluster_api_endpoint     = null
haproxy_enabled          = true
haproxy_bind_address     = null
haproxy_port             = 6443
allow_scheduling_on_control_planes = false
~~~

With `haproxy_enabled = true`, Terraform uses the HAProxy listener as `cluster_api_endpoint`. The default bind address is the Libvirt network gateway; override `haproxy_bind_address` only with an IPv4 address already assigned to the host running Docker. The bootstrap node must stay in the `control_planes` map and remain selected in `bootstrap_control_plane`.

### Enable HA on the existing cluster

Keep using the same project directory, `terraform.tfvars`, Terraform workspace, and State that manage the current cluster. Do not create a new workspace for this change: a new workspace has an empty State, so Terraform would create a new Image Factory schematic and require network access even if the ISO file exists in `.cache`.

Edit the existing `terraform.tfvars`: retain the current cluster, network, storage, and node values; add the extra control-plane entries needed for an odd-sized control plane (three is the usual test HA minimum); set `bootstrap_control_plane` to an existing control-plane key; and enable HAProxy:

~~~hcl
haproxy_enabled = true
cluster_api_endpoint = null
allow_scheduling_on_control_planes = false
~~~

Use the existing control-plane node map and add new nodes there. Do not replace the whole file with `terraform.tfvars.ha.example`, since that file describes a separate cluster. Check that the added node IP offsets and MAC addresses are unique and that the host has enough CPU and memory. Then review the plan and apply the change once:

~~~bash
./terraform.sh plan
./terraform.sh apply
~~~

In the existing workspace, Terraform already knows the Image Factory schematic, and the ISO cache script checks for the ISO before downloading it. The apply therefore reuses the current image artifacts; it does not bootstrap an unrelated second cluster. If the plan says the schematic will be **created**, stop before applying: you are not using the State that managed the current cluster, or that resource was removed from State. The `.cache` directory stores the ISO only; it cannot replace a missing Image Factory schematic resource or its State entry.

When `./terraform.sh apply` reaches the HA stage, it generates the backend configuration and starts HAProxy through Docker Compose before applying Talos machine configurations. This makes the selected API endpoint reachable while the nodes join. After Apply, inspect the service:

~~~bash
./scripts/haproxy.sh check
./scripts/haproxy.sh status
~~~

The Terraform provisioner and helper script render `ops/haproxy/haproxy.cfg` from the bind address, port, balancing algorithm, and Control Plane IP map; this generated file is ignored by Git. HAProxy runs as a Docker container with Linux host networking, so it does not depend on `apt`, `dnf`, or a distribution-specific HAProxy package. Any supported Linux distribution can run this mode if Docker Engine and Docker Compose v2 are installed, the Terraform user can access the Docker socket, and host networking is available. The project still requires a Linux KVM/Libvirt host.

The default bind address is the gateway address of the HA Libvirt network, which is present on the host bridge after Terraform creates the network. The API endpoint printed by Terraform and embedded in the Talos machine configuration uses that same address and port. This is a fixed host address, not a floating VIP. If you choose a different `haproxy_bind_address`, it must be assigned to the host and reachable from the Talos nodes and Kubernetes clients. Ensure host firewall rules permit TCP traffic to `haproxy_port`.

The HAProxy frontend uses TCP passthrough on the Kubernetes API port; it does not terminate Kubernetes TLS. HAProxy performs TCP health checks before forwarding new connections. Terraform stops the Compose service when the HA configuration is removed or destroyed. The helper can also render and start it manually:

~~~bash
./scripts/haproxy.sh logs
./scripts/haproxy.sh render
./scripts/haproxy.sh up
./scripts/haproxy.sh down
~~~

If you stop HAProxy manually with `down`, Terraform State still records the HA resource. Start it again with `./scripts/haproxy.sh up`, or let Terraform recreate it after a configuration change.

Use the externally managed mode when a different machine or network appliance provides the load balancer. In that case keep `haproxy_enabled = false`, set `cluster_api_endpoint` to the external HTTPS endpoint, and do not run `scripts/haproxy.sh up` for this workspace. Terraform does not configure operating-system packages or remotely install HAProxy.

The Docker-based HAProxy process on the Libvirt host is itself a single point of failure. This is acceptable for this local HA test profile, but it does not provide physical-host HA. Likewise, putting all three Control Plane VMs on one physical host only exercises Kubernetes-level Control Plane failover; host, power, storage, and network failures still take down the whole lab. A production deployment must place nodes and the API load balancer across independent failure domains and provide resilient storage, backups, monitoring, and secure shared State management.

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

Save the settings in your local `terraform.tfvars`, then run `./terraform.sh plan` to preview the effect. Stable map keys keep Terraform's node addresses stable when you append nodes. Renaming a key or changing a node's network identity can replace that VM; review the plan before applying.

Before applying, make sure the storage path is accessible to Libvirt and the Ubuntu host has enough free disk space and memory for all configured VMs.

## Initialize and review

Run Terraform from the repository root:

~~~bash
./terraform.sh init
./terraform.sh fmt -recursive
./terraform.sh validate
./terraform.sh plan
~~~

Review the plan before applying. On a fresh deployment it should include the Libvirt pool and network, one shared ISO volume, one system disk and KVM domain per node map entry, Talos configuration for every node, exactly one control-plane bootstrap, a cluster health check, and a kubeconfig resource.

## Provision the cluster

If the Registry mirror is enabled in `terraform.tfvars`, complete the Registry setup and image-push steps before the full apply. After a full destroy, the Registry guide first recreates the Libvirt network so Docker can bind to the gateway. Confirm that the Registry is reachable and contains the installer and Kubernetes images before proceeding; Talos is configured with `skipFallback = true`.

Apply the reviewed plan:

~~~bash
./terraform.sh apply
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

Do not use `./terraform.sh destroy` to pause the cluster; it removes the VM disks and cluster data. Avoid running `./terraform.sh plan` or `./terraform.sh apply` while the VMs are intentionally down: the Libvirt configuration declares them as running, and Terraform's Talos resources also need the nodes' APIs during refresh. Run Terraform operations after `./scripts/cluster.sh up` and the nodes have recovered.

If you intentionally run `./terraform.sh destroy`, Terraform removes the VM disks, network, and cluster data. Reapplying creates new nodes and bootstraps a new cluster; it is not a power-on operation. The local Docker Registry and its data under `ops/registry/runtime/` are separate from Terraform and remain on the host. When using the Registry mirror, recreate the Libvirt network and start the Registry before the full apply; see the Registry setup below.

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

After a full `./terraform.sh destroy`, the virtual network no longer exists. Recreate only the network first so the Registry can bind to its gateway. This is a one-time network bootstrap step; because the Libvirt module depends on the cached ISO, Terraform may also resolve/download that ISO cache. It does not create the VMs or bootstrap Kubernetes:

If `registry_mirror_enabled = true` in `terraform.tfvars`, `./terraform.sh` loads the Registry credentials from `ops/registry/runtime/credentials.env` automatically. If the CA has not been generated yet on a fresh checkout, leave the example setting `false` until the network and Registry are ready; then change it to `true` for the full cluster apply.

~~~bash
./terraform.sh init
./terraform.sh apply -target=module.libvirt.libvirt_network.this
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

The root Terraform module reads the CA from `ops/registry/runtime/certs/ca.crt`. Set `registry_mirror_enabled = true` in `terraform.tfvars`, and `./terraform.sh` loads the generated Registry credentials automatically so they are not written into that file:

~~~bash
test -s ops/registry/runtime/certs/ca.crt
./terraform.sh plan
~~~

Review the plan, then apply the reviewed configuration:

~~~bash
./terraform.sh apply
~~~

Terraform creates a `machine.registries.mirrors` entry for every host in `registry_mirror_sources`. It adds TLS CA and Basic Auth settings only when you provide them. The current configuration sets `skipFallback = true`: a missing image at the configured destination fails instead of being silently downloaded from its public source. Enabling or changing the mirror applies Talos machine configuration to every configured node; mirror-only changes do not recreate the VMs, restart containerd manually, or run Kubernetes bootstrap again. Keep any configured credentials available to every `./terraform.sh plan` and `./terraform.sh apply` that refreshes this configuration. If you also change registry authentication, account for the Talos v1.14 reboot requirement documented above.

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

The download cache is stored in .cache and keyed by the ISO URL. A successful download is kept across ./terraform.sh destroy runs; an interrupted download remains as a .part file and is downloaded again on the next apply.

Check the local cache:

~~~bash
ls -lh .cache/talos-*.iso
file .cache/talos-*.iso
~~~

If Terraform reports a Libvirt stream error such as PROTOCOL_ERROR while uploading the ISO, first confirm that the cached ISO exists and is non-empty, then retry ./terraform.sh apply. ./terraform.sh destroy deletes the Libvirt ISO volume, but it does not delete the project-local cache.

### Libvirt reports an immutable volume or ISO format mismatch

Libvirt storage volumes cannot be updated in place. The ISO volume declares format iso and the system disk declares qcow2, matching Libvirt's readback format. If a volume from an earlier configuration has stale metadata, Terraform may report an inconsistent result such as raw versus iso or Update Not Supported.

Review the replacement plan before applying it:

~~~bash
./terraform.sh plan -replace=module.libvirt.libvirt_volume.talos_iso
~~~

If the plan is correct, apply the same replacement:

~~~bash
./terraform.sh apply -replace=module.libvirt.libvirt_volume.talos_iso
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

After resolving the underlying boot or connectivity issue, review ./terraform.sh plan and rerun ./terraform.sh apply. Avoid repeating bootstrap blindly or destroying a disk that may contain an initialized cluster.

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

The sample control-plane virtual capacity is 80 GiB; the sample worker disk is 40 GiB. Both formats should be qcow2. A volume only a few KiB in size cannot hold Talos partitions. The module calculates capacity in bytes and explicitly declares qcow2. Replacing the control-plane disk deletes the installation and cluster data; replacing the worker disk removes that node's local state. Inspect `./terraform.sh plan` before applying either replacement.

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
./terraform.sh destroy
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
