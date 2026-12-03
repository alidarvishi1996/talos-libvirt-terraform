variable "cluster_name" {
  description = "Name used for the Kubernetes cluster and its libvirt resources."
  type        = string
  default     = "talos-lab"

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.cluster_name))
    error_message = "cluster_name must be a lowercase DNS label."
  }
}

variable "talos_version" {
  description = "Pinned stable Talos release used for both the boot ISO and installer."
  type        = string
  default     = "v1.14.7"

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.talos_version))
    error_message = "talos_version must be a stable version such as v1.14.7."
  }
}

variable "kubernetes_version" {
  description = "Kubernetes release baked into the generated Talos machine configuration."
  type        = string
  default     = "1.37.0"

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.kubernetes_version))
    error_message = "kubernetes_version must look like 1.37.0 (without a leading v)."
  }
}

variable "libvirt_uri" {
  description = "Libvirt connection URI. qemu:///system is recommended on Ubuntu."
  type        = string
  default     = "qemu:///system"
}

variable "storage_pool_name" {
  description = "Name of the Terraform-managed libvirt directory storage pool."
  type        = string
  default     = "talos-lab"
}

variable "storage_pool_path" {
  description = "Host directory where both VM disks and the shared ISO will be stored."
  type        = string
  default     = "/var/lib/libvirt/images/talos-lab"

  validation {
    condition     = startswith(var.storage_pool_path, "/")
    error_message = "storage_pool_path must be an absolute host path."
  }
}

variable "network_cidr" {
  description = "Private NAT subnet for both Talos VMs; choose a range that does not overlap your LAN or VPNs."
  type        = string
  default     = "192.168.150.0/24"

  validation {
    condition     = can(cidrhost(var.network_cidr, 200))
    error_message = "network_cidr must be an IPv4 CIDR large enough for the reserved DHCP range."
  }
}

variable "vm_mac_address" {
  description = "Stable MAC address used by libvirt DHCP to reserve the node IP."
  type        = string
  default     = "52:54:00:15:00:10"

  validation {
    condition     = can(regex("^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$", var.vm_mac_address))
    error_message = "vm_mac_address must be a colon-separated MAC address."
  }
}

variable "worker_vm_mac_address" {
  description = "Stable MAC address used by libvirt DHCP to reserve the worker node IP."
  type        = string
  default     = "52:54:00:15:00:11"

  validation {
    condition     = can(regex("^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$", var.worker_vm_mac_address)) && lower(var.worker_vm_mac_address) != lower(var.vm_mac_address)
    error_message = "worker_vm_mac_address must be a valid MAC address different from vm_mac_address."
  }
}

variable "qemu_uid" {
  description = "Numeric UID of libvirt's QEMU account on the Ubuntu host (libvirt-qemu by default)."
  type        = string
  default     = "64055"

  validation {
    condition     = can(regex("^[0-9]+$", var.qemu_uid))
    error_message = "qemu_uid must be a numeric UID."
  }
}

variable "qemu_gid" {
  description = "Numeric GID of libvirt's QEMU account's primary group on the Ubuntu host."
  type        = string
  default     = "64055"

  validation {
    condition     = can(regex("^[0-9]+$", var.qemu_gid))
    error_message = "qemu_gid must be a numeric GID."
  }
}

variable "vcpu" {
  description = "Number of virtual CPUs assigned to the control-plane node."
  type        = number
  default     = 4

  validation {
    condition     = var.vcpu >= 2 && floor(var.vcpu) == var.vcpu
    error_message = "vcpu must be a whole number of at least 2."
  }
}

variable "memory_mib" {
  description = "Control-plane memory in MiB. 8192 MiB is a practical starting point for the lab node."
  type        = number
  default     = 8192

  validation {
    condition     = var.memory_mib >= 4096 && floor(var.memory_mib) == var.memory_mib
    error_message = "memory_mib must be a whole number of at least 4096."
  }
}

variable "system_disk_gib" {
  description = "Persistent Talos and Kubernetes data disk size in GiB."
  type        = number
  default     = 80

  validation {
    condition     = var.system_disk_gib >= 40 && floor(var.system_disk_gib) == var.system_disk_gib
    error_message = "system_disk_gib must be a whole number of at least 40."
  }
}

variable "worker_vcpu" {
  description = "Number of virtual CPUs assigned to the worker node."
  type        = number
  default     = 2

  validation {
    condition     = var.worker_vcpu >= 2 && floor(var.worker_vcpu) == var.worker_vcpu
    error_message = "worker_vcpu must be a whole number of at least 2."
  }
}

variable "worker_memory_mib" {
  description = "Memory in MiB assigned to the worker node."
  type        = number
  default     = 4096

  validation {
    condition     = var.worker_memory_mib >= 4096 && floor(var.worker_memory_mib) == var.worker_memory_mib
    error_message = "worker_memory_mib must be a whole number of at least 4096."
  }
}

variable "worker_system_disk_gib" {
  description = "Persistent Talos and Kubernetes data disk size for the worker node."
  type        = number
  default     = 40

  validation {
    condition     = var.worker_system_disk_gib >= 40 && floor(var.worker_system_disk_gib) == var.worker_system_disk_gib
    error_message = "worker_system_disk_gib must be a whole number of at least 40."
  }
}

variable "registry_mirror_enabled" {
  description = "Configure Talos to mirror factory.talos.dev, ghcr.io, and registry.k8s.io through the local OCI registry."
  type        = bool
  default     = false
}

variable "registry_endpoint" {
  description = "Host and port of the local OCI registry, without a URL scheme."
  type        = string
  default     = "192.168.150.1:5000"
}

variable "registry_ca_file" {
  description = "Local PEM CA certificate file used to verify the private registry TLS certificate."
  type        = string
  default     = "ops/registry/runtime/certs/ca.crt"
}

variable "registry_username" {
  description = "Username Talos uses to authenticate to the local OCI registry. Pass through TF_VAR_registry_username."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition     = !var.registry_mirror_enabled || (var.registry_username != null && trimspace(var.registry_username) != "")
    error_message = "Set registry_username when registry_mirror_enabled is true."
  }
}

variable "registry_password" {
  description = "Password Talos uses to authenticate to the local OCI registry. Pass through TF_VAR_registry_password."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition     = !var.registry_mirror_enabled || (var.registry_password != null && var.registry_password != "")
    error_message = "Set registry_password when registry_mirror_enabled is true."
  }
}
