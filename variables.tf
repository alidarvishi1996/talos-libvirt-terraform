variable "cluster_name" {
  description = "Kubernetes cluster name used in the generated Talos configuration."
  type        = string

  validation {
    condition     = length(var.cluster_name) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.cluster_name))
    error_message = "cluster_name must be a lowercase DNS label with at most 63 characters."
  }
}

variable "control_plane_name" {
  description = "Talos hostname and Libvirt domain name for the control-plane node."
  type        = string

  validation {
    condition     = length(var.control_plane_name) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.control_plane_name))
    error_message = "control_plane_name must be a lowercase DNS label with at most 63 characters."
  }
}

variable "worker_name" {
  description = "Talos hostname and Libvirt domain name for the worker node."
  type        = string

  validation {
    condition     = length(var.worker_name) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.worker_name)) && var.worker_name != var.control_plane_name
    error_message = "worker_name must be a lowercase DNS label, at most 63 characters, and different from control_plane_name."
  }
}

variable "talos_version" {
  description = "Pinned stable Talos release used for the boot ISO and installer."
  type        = string

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.talos_version))
    error_message = "talos_version must be a stable version such as v1.14.7."
  }
}

variable "talos_platform" {
  description = "Talos Image Factory platform for the VM boot media."
  type        = string

  validation {
    condition     = var.talos_platform == "metal"
    error_message = "This KVM ISO deployment currently requires talos_platform = \"metal\"."
  }
}

variable "kubernetes_version" {
  description = "Kubernetes release baked into the generated Talos machine configuration."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.kubernetes_version))
    error_message = "kubernetes_version must look like 1.37.0 (without a leading v)."
  }
}

variable "libvirt_uri" {
  description = "Libvirt connection URI, for example qemu:///system on Ubuntu."
  type        = string
}

variable "storage_pool_name" {
  description = "Name of the Terraform-managed Libvirt directory storage pool."
  type        = string
}

variable "storage_pool_path" {
  description = "Absolute host directory where the VM disks and shared ISO are stored."
  type        = string

  validation {
    condition     = startswith(var.storage_pool_path, "/")
    error_message = "storage_pool_path must be an absolute host path."
  }
}

variable "network_name" {
  description = "Name of the private Libvirt NAT network."
  type        = string
}

variable "network_cidr" {
  description = "Private IPv4 subnet used by the Libvirt network."
  type        = string

  validation {
    condition     = can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}/[0-9]{1,2}$", var.network_cidr)) && can(cidrhost(var.network_cidr, 1))
    error_message = "network_cidr must be a valid IPv4 CIDR with usable host addresses."
  }
}

variable "gateway_host_offset" {
  description = "Host offset within network_cidr for the Libvirt gateway and local registry bind address."
  type        = number

  validation {
    condition     = var.gateway_host_offset > 0 && floor(var.gateway_host_offset) == var.gateway_host_offset && can(cidrhost(var.network_cidr, var.gateway_host_offset))
    error_message = "gateway_host_offset must be a positive whole-number host offset inside network_cidr."
  }
}

variable "control_plane_host_offset" {
  description = "Host offset within network_cidr reserved for the control-plane VM."
  type        = number

  validation {
    condition     = var.control_plane_host_offset > 0 && floor(var.control_plane_host_offset) == var.control_plane_host_offset && can(cidrhost(var.network_cidr, var.control_plane_host_offset)) && var.control_plane_host_offset != var.gateway_host_offset
    error_message = "control_plane_host_offset must be a positive whole-number host offset inside network_cidr and differ from the gateway offset."
  }
}

variable "worker_host_offset" {
  description = "Host offset within network_cidr reserved for the worker VM."
  type        = number

  validation {
    condition     = var.worker_host_offset > 0 && floor(var.worker_host_offset) == var.worker_host_offset && can(cidrhost(var.network_cidr, var.worker_host_offset)) && !contains([var.gateway_host_offset, var.control_plane_host_offset], var.worker_host_offset)
    error_message = "worker_host_offset must be a positive whole-number host offset inside network_cidr and differ from the gateway and control-plane offsets."
  }
}

variable "dhcp_start_host_offset" {
  description = "First host offset in the dynamic Libvirt DHCP range."
  type        = number

  validation {
    condition     = var.dhcp_start_host_offset > 0 && floor(var.dhcp_start_host_offset) == var.dhcp_start_host_offset && can(cidrhost(var.network_cidr, var.dhcp_start_host_offset))
    error_message = "dhcp_start_host_offset must be a positive whole-number host offset inside network_cidr."
  }
}

variable "dhcp_end_host_offset" {
  description = "Last host offset in the dynamic Libvirt DHCP range."
  type        = number

  validation {
    condition = (
      var.dhcp_end_host_offset >= var.dhcp_start_host_offset &&
      floor(var.dhcp_end_host_offset) == var.dhcp_end_host_offset &&
      can(cidrhost(var.network_cidr, var.dhcp_end_host_offset)) &&
      !contains([var.gateway_host_offset, var.control_plane_host_offset, var.worker_host_offset], var.dhcp_start_host_offset) &&
      !contains([var.gateway_host_offset, var.control_plane_host_offset, var.worker_host_offset], var.dhcp_end_host_offset) &&
      !(var.dhcp_start_host_offset <= var.gateway_host_offset && var.gateway_host_offset <= var.dhcp_end_host_offset) &&
      !(var.dhcp_start_host_offset <= var.control_plane_host_offset && var.control_plane_host_offset <= var.dhcp_end_host_offset) &&
      !(var.dhcp_start_host_offset <= var.worker_host_offset && var.worker_host_offset <= var.dhcp_end_host_offset)
    )
    error_message = "DHCP offsets must form a valid range inside network_cidr and must not include the gateway or either node address."
  }
}

variable "control_plane_vm_mac_address" {
  description = "Stable MAC address used by Libvirt DHCP to reserve the control-plane IP."
  type        = string

  validation {
    condition     = can(regex("^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$", var.control_plane_vm_mac_address))
    error_message = "control_plane_vm_mac_address must be a colon-separated MAC address."
  }
}

variable "worker_vm_mac_address" {
  description = "Stable MAC address used by Libvirt DHCP to reserve the worker IP."
  type        = string

  validation {
    condition     = can(regex("^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$", var.worker_vm_mac_address)) && lower(var.worker_vm_mac_address) != lower(var.control_plane_vm_mac_address)
    error_message = "worker_vm_mac_address must be a valid MAC address different from control_plane_vm_mac_address."
  }
}

variable "qemu_uid" {
  description = "Numeric UID of Libvirt's QEMU account on the Ubuntu host."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.qemu_uid))
    error_message = "qemu_uid must be a numeric UID."
  }
}

variable "qemu_gid" {
  description = "Numeric GID of Libvirt's QEMU account's primary group on the Ubuntu host."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.qemu_gid))
    error_message = "qemu_gid must be a numeric GID."
  }
}

variable "control_plane_vcpu" {
  description = "Number of virtual CPUs assigned to the control-plane node."
  type        = number

  validation {
    condition     = var.control_plane_vcpu >= 2 && floor(var.control_plane_vcpu) == var.control_plane_vcpu
    error_message = "control_plane_vcpu must be a whole number of at least 2."
  }
}

variable "control_plane_memory_mib" {
  description = "Memory in MiB assigned to the control-plane node."
  type        = number

  validation {
    condition     = var.control_plane_memory_mib >= 4096 && floor(var.control_plane_memory_mib) == var.control_plane_memory_mib
    error_message = "control_plane_memory_mib must be a whole number of at least 4096."
  }
}

variable "control_plane_system_disk_gib" {
  description = "Persistent Talos and Kubernetes data disk size for the control-plane node."
  type        = number

  validation {
    condition     = var.control_plane_system_disk_gib >= 40 && floor(var.control_plane_system_disk_gib) == var.control_plane_system_disk_gib
    error_message = "control_plane_system_disk_gib must be a whole number of at least 40."
  }
}

variable "worker_vcpu" {
  description = "Number of virtual CPUs assigned to the worker node."
  type        = number

  validation {
    condition     = var.worker_vcpu >= 2 && floor(var.worker_vcpu) == var.worker_vcpu
    error_message = "worker_vcpu must be a whole number of at least 2."
  }
}

variable "worker_memory_mib" {
  description = "Memory in MiB assigned to the worker node."
  type        = number

  validation {
    condition     = var.worker_memory_mib >= 4096 && floor(var.worker_memory_mib) == var.worker_memory_mib
    error_message = "worker_memory_mib must be a whole number of at least 4096."
  }
}

variable "worker_system_disk_gib" {
  description = "Persistent Talos and Kubernetes data disk size for the worker node."
  type        = number

  validation {
    condition     = var.worker_system_disk_gib >= 40 && floor(var.worker_system_disk_gib) == var.worker_system_disk_gib
    error_message = "worker_system_disk_gib must be a whole number of at least 40."
  }
}

variable "talos_install_disk" {
  description = "Block device on each VM where Talos should install, for example /dev/vda."
  type        = string

  validation {
    condition     = startswith(var.talos_install_disk, "/dev/")
    error_message = "talos_install_disk must be a device path under /dev."
  }
}

variable "registry_mirror_enabled" {
  description = "Configure Talos to mirror factory.talos.dev, ghcr.io, and registry.k8s.io through the local OCI registry."
  type        = bool
}

variable "registry_port" {
  description = "Host TCP port used by the optional local OCI registry."
  type        = number

  validation {
    condition     = var.registry_port >= 1 && var.registry_port <= 65535 && floor(var.registry_port) == var.registry_port
    error_message = "registry_port must be a whole number between 1 and 65535."
  }
}

variable "registry_ca_file" {
  description = "Repository-relative or absolute PEM CA path used to verify the private registry TLS certificate."
  type        = string

  validation {
    condition     = trimspace(var.registry_ca_file) != ""
    error_message = "registry_ca_file must be a non-empty path."
  }
}

variable "registry_username" {
  description = "Username Talos uses to authenticate to the local OCI registry; pass via TF_VAR_registry_username."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition     = !var.registry_mirror_enabled || (var.registry_username != null && trimspace(var.registry_username) != "")
    error_message = "Set registry_username when registry_mirror_enabled is true."
  }
}

variable "registry_password" {
  description = "Password Talos uses to authenticate to the local OCI registry; pass via TF_VAR_registry_password."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition     = !var.registry_mirror_enabled || (var.registry_password != null && var.registry_password != "")
    error_message = "Set registry_password when registry_mirror_enabled is true."
  }
}
