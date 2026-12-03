# Talos Linux Kubernetes on KVM/libvirt with Terraform

Terraform configuration for provisioning Talos Linux Kubernetes infrastructure on an Ubuntu host using KVM and Libvirt. The initial deployment in this repository is a single-node cluster; the modules provide a foundation for extending the project as the topology grows.

The configuration uses the official Talos Terraform provider and the Libvirt provider. It does not use VMware, VirtualBox, or Vagrant.

## Current deployment

The current baseline creates one Talos VM that serves as the Kubernetes control plane and is schedulable for application workloads. The control-plane scheduling taint is removed in the generated Talos configuration.

This is a lab and learning setup, not a highly available production cluster. The VM uses a private Libvirt NAT network, so its Kubernetes API and workloads are not exposed directly to the LAN. Talos has no SSH shell; use talosctl for the Talos API and kubectl for Kubernetes.

Treat this as the project's initial single-node milestone. When node-join support is implemented, update this README's topology, per-node settings, networking, join/bootstrap procedure, validation commands, and troubleshooting guidance to match the new deployment.

## What Terraform manages

- A Talos Image Factory schematic with serial boot logging enabled.
- A Talos ISO download cache under the project-local .cache directory.
- A Libvirt storage pool and private NAT network with a stable DHCP reservation.
- An 80 GiB qcow2 system disk and a headless KVM virtual machine.
- Talos machine secrets and generated control-plane configuration.
- Talos installation, Kubernetes bootstrap, cluster health checks, and kubeconfig retrieval.

The ISO cache is outside the Libvirt pool. terraform destroy removes the VM and Libvirt volumes but keeps the cached ISO for the next apply.

## Architecture

~~~mermaid
flowchart LR
    TF[Terraform CLI] --> LP[Libvirt provider]
    TF --> TP[Talos provider]
    LP --> HOST[Ubuntu host: KVM and Libvirt]
    HOST --> NET[Private NAT network]
    NET --> VM[Talos Linux VM]
    VM --> K8S[Kubernetes control plane]
    VM --> WORKLOADS[Schedulable workloads]
    TP --> API[Talos API on the VM]
    K8S --> KC[Kubeconfig output]
~~~

## Repository layout

| Path | Purpose |
| --- | --- |
| main.tf | Connects the modules and manages the persistent ISO cache. |
| providers.tf | Pins Terraform and provider requirements. |
| variables.tf | Deployment inputs and validation rules. |
| outputs.tf | Node address and sensitive Talos/Kubernetes client configurations. |
| terraform.tfvars.example | Safe example values for a local deployment. |
| modules/talos_image | Talos Image Factory schematic and image URLs. |
| modules/libvirt | Storage pool, network, volumes, and KVM domain. |
| modules/talos_cluster | Talos secrets/configuration, bootstrap, health check, and kubeconfig. |
| scripts/preflight.sh | Checks host tools, KVM access, and the Libvirt system connection. |
| scripts/cache-talos-iso.sh | Downloads and reuses the project-local Talos ISO cache. |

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
- Internet access from the Ubuntu host to download the Talos ISO and from the VM to reach container registries.

Terraform installation instructions are maintained by HashiCorp: [Install Terraform](https://developer.hashicorp.com/terraform/install).

## Prepare the Ubuntu host

Install KVM, Libvirt, and the supporting tools:

~~~bash
sudo apt update
sudo apt install -y \
  qemu-system-x86 qemu-utils cpu-checker \
  libvirt-daemon-system libvirt-daemon-driver-qemu libvirt-daemon-driver-network \
  libvirt-daemon-config-network libvirt-clients virtinst \
  curl bash-completion
sudo systemctl enable --now libvirtd
sudo usermod -aG libvirt,kvm "$USER"
~~~

QEMU packages provide the virtual machine emulator and qemu-img disk inspection tool. Libvirt packages provide the system daemon, QEMU and network drivers, NAT network configuration, and virsh/host-validation commands. cpu-checker provides the optional kvm-ok check. curl is used by the ISO cache script, and bash-completion provides shell completion support for talosctl.

Log out and back in so the new group membership takes effect. Then check hardware virtualization and the system Libvirt connection:

~~~bash
sudo virt-host-validate qemu
kvm-ok
virsh -c qemu:///system list --all
./scripts/preflight.sh
~~~

The preflight script checks for Terraform, virsh, kubectl, curl, a visible CPU virtualization flag, read/write access to /dev/kvm, and access to qemu:///system.

The default QEMU UID and GID are 64055. Check the actual account on the host before applying:

~~~bash
id -u libvirt-qemu
id -g libvirt-qemu
~~~

If either value differs, set qemu_uid and qemu_gid in terraform.tfvars. The VM disk and ISO are assigned to the QEMU account. The Libvirt domain attaches the volume paths explicitly so Ubuntu's virt-aa-helper can account for them in the VM's AppArmor profile.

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
| storage_pool_path | /var/lib/libvirt/images/talos-lab | Host directory for the ISO volume and system disk. |
| libvirt_uri | qemu:///system | Recommended system Libvirt connection on Ubuntu. |

The VM receives a reserved address at offset 10 in the configured subnet. With the default network, the address is 192.168.150.10 and the gateway is 192.168.150.1. The DHCP range is .100 through .200.

The root module validates common inputs. Keep the system disk on a path that Libvirt can access and make sure the Ubuntu host has enough free space.

## Initialize and review

Run Terraform from the repository root:

~~~bash
terraform init
terraform fmt -recursive
terraform validate
terraform plan
~~~

Review the plan before applying. It should include the Libvirt pool and network, ISO and system-disk volumes, one KVM domain, Talos configuration and bootstrap resources, a cluster health check, and a kubeconfig resource.

## Provision the cluster

Apply the reviewed plan:

~~~bash
terraform apply
~~~

Terraform performs the following sequence:

1. Creates the Talos Image Factory schematic and resolves the official ISO and installer URLs.
2. Downloads the ISO into .cache if it is not already cached, then uploads the cached file into the Libvirt pool.
3. Creates a qcow2 system disk and the KVM VM. The VM uses host CPU passthrough, a serial console, a stable MAC address, and boot order that falls back from the empty disk to the ISO.
4. Starts the VM and waits for its reserved DHCP address.
5. Applies Talos configuration, installs Talos to /dev/vda, and removes the control-plane NoSchedule taint.
6. Bootstraps Kubernetes, waits for cluster health, and retrieves the kubeconfig.

The first apply can take several minutes while the ISO and Kubernetes images are downloaded. Later applies reuse the local ISO cache. The VM requires outbound access to the registries hosting the Kubernetes images.

## Retrieve credentials and verify the cluster

After apply completes, write the generated client configurations to local files:

~~~bash
terraform output node_ip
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

The node should be Ready, and the last command should return no taints. If cluster_name was changed, use that node name in the command.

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

The domain uses a serial console rather than a graphical display:

~~~bash
virsh -c qemu:///system console talos-lab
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

The default virtual capacity is 80 GiB and the format should be qcow2. A volume only a few KiB in size cannot hold Talos partitions. The module calculates capacity in bytes and explicitly declares qcow2. Replacing a malformed system disk deletes the installation and cluster data on it, so inspect terraform plan before applying.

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

This removes the VM, its system disk, the Libvirt ISO volume, NAT network, and storage pool. The local .cache copy of the ISO remains. Kubernetes data stored on the VM disk will be lost.

## References

- [Talos Terraform provider](https://registry.terraform.io/providers/siderolabs/talos/0.12.0)
- [Libvirt Terraform provider](https://registry.terraform.io/providers/dmacvicar/libvirt/0.9.9)
- [Talos Image Factory](https://factory.talos.dev/)
- [Talos documentation](https://docs.siderolabs.com/talos/)
- [Terraform installation](https://developer.hashicorp.com/terraform/install)
