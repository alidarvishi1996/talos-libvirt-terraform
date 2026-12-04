variable "cluster_name" {
  description = "Kubernetes cluster name used in the generated Talos configuration."
  type        = string

  validation {
    condition     = length(var.cluster_name) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.cluster_name))
    error_message = "cluster_name must be a lowercase DNS label with at most 63 characters."
  }
}

variable "cluster_domain" {
  description = "DNS domain used by Kubernetes Services, commonly cluster.local."
  type        = string

  validation {
    condition = (
      length(var.cluster_domain) <= 253 &&
      length(var.cluster_domain) > 0 &&
      alltrue([
        for label in split(".", var.cluster_domain) :
        length(label) > 0 && length(label) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", label))
      ])
    )
    error_message = "cluster_domain must be a valid lowercase DNS domain, such as cluster.local."
  }
}

variable "cluster_api_endpoint" {
  description = "Optional stable Kubernetes API endpoint, for example https://k8s.example.net:6443. Required for multiple control planes; otherwise the bootstrap node is used."
  type        = string
  default     = null

  validation {
    condition     = var.cluster_api_endpoint == null || can(regex("^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?$", var.cluster_api_endpoint))
    error_message = "cluster_api_endpoint must be an HTTPS URL with a DNS name or IPv4 address and an optional port."
  }
}

variable "control_planes" {
  description = "Control-plane nodes keyed by their unique Talos/Kubernetes hostname. Use an odd count for etcd quorum."
  type = map(object({
    host_offset     = number
    mac_address     = string
    vcpu            = number
    memory_mib      = number
    system_disk_gib = number
  }))

  validation {
    condition = (
      length(var.control_planes) >= 1 &&
      (length(var.control_planes) == 1 || length(var.control_planes) % 2 == 1) &&
      (length(var.control_planes) == 1 || var.cluster_api_endpoint != null)
    )
    error_message = "Use one control plane or an odd number (3, 5, and so on); for multiple control planes, set cluster_api_endpoint to a stable VIP or load-balancer URL."
  }
}

variable "workers" {
  description = "Worker nodes keyed by their unique Talos/Kubernetes hostname. Set to an empty map when no workers are needed."
  type = map(object({
    host_offset     = number
    mac_address     = string
    vcpu            = number
    memory_mib      = number
    system_disk_gib = number
  }))

  validation {
    condition = (
      length(setintersection(toset(keys(var.control_planes)), toset(keys(var.workers)))) == 0 &&
      length(distinct(concat(
        [for node in values(var.control_planes) : node.host_offset],
        [for node in values(var.workers) : node.host_offset]
      ))) == length(var.control_planes) + length(var.workers) &&
      length(distinct([
        for node in concat(values(var.control_planes), values(var.workers)) : lower(node.mac_address)
      ])) == length(var.control_planes) + length(var.workers) &&
      alltrue([
        for name in concat(keys(var.control_planes), keys(var.workers)) :
        length(name) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", name))
      ]) &&
      alltrue([
        for node in concat(values(var.control_planes), values(var.workers)) :
        node.host_offset > 0 &&
        floor(node.host_offset) == node.host_offset &&
        can(cidrhost(var.network_cidr, node.host_offset)) &&
        node.host_offset != var.gateway_host_offset &&
        (node.host_offset < var.dhcp_start_host_offset || node.host_offset > var.dhcp_end_host_offset) &&
        can(regex("^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$", node.mac_address)) &&
        node.vcpu >= 2 && floor(node.vcpu) == node.vcpu &&
        node.memory_mib >= 4096 && floor(node.memory_mib) == node.memory_mib &&
        node.system_disk_gib >= 40 && floor(node.system_disk_gib) == node.system_disk_gib
      ])
    )
    error_message = "Node names and MACs must be unique and valid; host offsets must be unique, inside network_cidr, outside the gateway/DHCP range, and VM sizes must meet the documented minimums."
  }
}

variable "bootstrap_control_plane" {
  description = "Map key of the control-plane node that initializes etcd. Keep this node selected for the lifetime of the cluster."
  type        = string

  validation {
    condition     = contains(keys(var.control_planes), var.bootstrap_control_plane)
    error_message = "bootstrap_control_plane must match a key in control_planes."
  }
}

variable "pod_subnets" {
  description = "One or more IPv4 CIDRs allocated to Kubernetes Pods. Select values that do not overlap the Libvirt network or service subnets."
  type        = list(string)

  validation {
    condition = (
      length(var.pod_subnets) > 0 &&
      length(distinct(var.pod_subnets)) == length(var.pod_subnets) &&
      alltrue([
        for subnet in var.pod_subnets :
        can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}/[0-9]{1,2}$", subnet)) && can(cidrhost(subnet, 0))
      ])
    )
    error_message = "pod_subnets must contain one or more valid, unique IPv4 CIDRs."
  }
}

variable "service_subnets" {
  description = "One or more IPv4 CIDRs allocated to Kubernetes Services. Select values that do not overlap the Libvirt network or pod subnets."
  type        = list(string)

  validation {
    condition = (
      length(var.service_subnets) > 0 &&
      length(distinct(var.service_subnets)) == length(var.service_subnets) &&
      alltrue([
        for subnet in var.service_subnets :
        can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}/[0-9]{1,2}$", subnet)) && can(cidrhost(subnet, 0))
      ])
    )
    error_message = "service_subnets must contain one or more valid, unique IPv4 CIDRs."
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
      var.gateway_host_offset < var.dhcp_start_host_offset
    )
    error_message = "DHCP offsets must form a valid range inside network_cidr and must not contain the gateway or any node address."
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

variable "talos_install_disk" {
  description = "Block device on each VM where Talos should install, for example /dev/vda."
  type        = string

  validation {
    condition     = startswith(var.talos_install_disk, "/dev/")
    error_message = "talos_install_disk must be a device path under /dev."
  }
}

variable "registry_mirror_enabled" {
  description = "Configure Talos to mirror the selected upstream registry hosts through the configured OCI endpoint."
  type        = bool
}

variable "registry_mirror_sources" {
  description = "Upstream registry hosts that Talos should redirect to registry_mirror_endpoint."
  type        = set(string)
  default     = ["factory.talos.dev", "ghcr.io", "registry.k8s.io", "docker.io", "quay.io"]

  validation {
    condition = (
      length(var.registry_mirror_sources) > 0 &&
      alltrue([
        for source in var.registry_mirror_sources :
        can(regex("^[a-z0-9][a-z0-9.-]*(:[0-9]{1,5})?$", source))
      ])
    )
    error_message = "registry_mirror_sources must contain valid lowercase registry hostnames, optionally with a port."
  }
}

variable "registry_mirror_endpoint" {
  description = "Optional mirror endpoint authority (hostname or IPv4, optionally with port), without a scheme. Defaults to the Libvirt gateway and registry_port."
  type        = string
  default     = null

  validation {
    condition = (
      var.registry_mirror_endpoint == null || (
        can(regex("^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]{1,5})?$", var.registry_mirror_endpoint)) &&
        try(tonumber(split(":", var.registry_mirror_endpoint)[1]), 443) >= 1 &&
        try(tonumber(split(":", var.registry_mirror_endpoint)[1]), 443) <= 65535
      )
    )
    error_message = "registry_mirror_endpoint must be a hostname or IPv4 address with an optional port, without https:// or a path."
  }
}

variable "registry_port" {
  description = "Host TCP port used by the optional local OCI registry."
  type        = number
  default     = 5000

  validation {
    condition     = var.registry_port >= 1 && var.registry_port <= 65535 && floor(var.registry_port) == var.registry_port
    error_message = "registry_port must be a whole number between 1 and 65535."
  }
}

variable "registry_ca_file" {
  description = "Optional repository-relative or absolute PEM CA path for a mirror endpoint that uses a private or custom TLS CA."
  type        = string
  default     = null

  validation {
    condition     = var.registry_ca_file == null || trimspace(var.registry_ca_file) != ""
    error_message = "registry_ca_file must be null or a non-empty path."
  }
}

variable "registry_username" {
  description = "Optional username Talos uses to authenticate to the OCI mirror endpoint; pass via TF_VAR_registry_username."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition = (
      (var.registry_username == null && var.registry_password == null) ||
      (var.registry_username != null && trimspace(var.registry_username) != "" && var.registry_password != null && var.registry_password != "")
    )
    error_message = "Set both registry_username and registry_password for an authenticated mirror, or leave both unset for a public mirror."
  }
}

variable "registry_password" {
  description = "Optional password Talos uses to authenticate to the OCI mirror endpoint; pass via TF_VAR_registry_password."
  type        = string
  sensitive   = true
  default     = null
}
