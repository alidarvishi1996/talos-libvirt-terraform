variable "control_plane_name" {
  description = "Talos hostname and Libvirt domain name for the control-plane node."
  type        = string
}

variable "worker_name" {
  description = "Talos hostname and Libvirt domain name for the worker node."
  type        = string
}

variable "iso_url" {
  description = "URL or local absolute path of the cached Talos ISO."
  type        = string
}

variable "libvirt_uri" {
  type = string
}

variable "control_plane_memory_mib" {
  type = number
}

variable "control_plane_system_disk_gib" {
  type = number
}

variable "control_plane_vcpu" {
  type = number
}

variable "control_plane_vm_mac_address" {
  type = string
}

variable "control_plane_ip" {
  type = string
}

variable "worker_ip" {
  type = string
}

variable "network_name" {
  type = string
}

variable "network_gateway_ip" {
  type = string
}

variable "network_cidr" {
  type = string
}

variable "dhcp_start_ip" {
  type = string
}

variable "dhcp_end_ip" {
  type = string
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

variable "worker_vm_mac_address" {
  type = string
}

variable "worker_memory_mib" {
  type = number
}

variable "worker_system_disk_gib" {
  type = number
}

variable "worker_vcpu" {
  type = number
}
