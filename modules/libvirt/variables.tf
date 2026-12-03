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

variable "memory_mib" {
  type = number
}

variable "network_cidr" {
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

variable "system_disk_gib" {
  type = number
}

variable "vcpu" {
  type = number
}

variable "vm_mac_address" {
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
