variable "cluster_name" {
  type = string
}

variable "installer_image" {
  description = "Talos Image Factory installer image used to install Talos to the VM disk."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes release baked into the generated machine configuration."
  type        = string
}

variable "node_ip" {
  description = "Stable private IP of the single Talos control-plane node."
  type        = string
}

variable "system_disk_generation" {
  description = "Opaque value that changes when the Libvirt system disk is replaced."
  type        = string
}

variable "talos_version" {
  type = string
}
