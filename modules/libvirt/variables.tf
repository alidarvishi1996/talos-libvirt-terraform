variable "bootstrap_control_plane" {
  description = "Control-plane name used to retain the existing shared ISO volume name."
  type        = string
}

variable "cluster_name" {
  type = string
}

variable "iso_url" {
  description = "URL or local absolute path of the cached Talos ISO."
  type        = string
}

variable "libvirt_uri" {
  type = string
}

variable "network_cidr" {
  type = string
}

variable "network_gateway_ip" {
  type = string
}

variable "network_name" {
  type = string
}

variable "dhcp_start_ip" {
  type = string
}

variable "dhcp_end_ip" {
  type = string
}

variable "nodes" {
  description = "All control-plane and worker nodes keyed by their stable hostname."
  type = map(object({
    host_offset     = number
    mac_address     = string
    vcpu            = number
    memory_mib      = number
    system_disk_gib = number
    ip              = string
    role            = string
  }))
}

variable "qemu_gid" {
  type = string
}

variable "qemu_uid" {
  type = string
}

variable "storage_pool_name" {
  type = string
}

variable "storage_pool_path" {
  type = string
}
