variable "cluster_name" {
  type = string
}

variable "control_plane_name" {
  description = "Hostname assigned to the control-plane Talos machine and Kubernetes node."
  type        = string
}

variable "worker_name" {
  description = "Hostname assigned to the worker Talos machine and Kubernetes node."
  type        = string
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
  description = "Stable private IP of the Talos control-plane node."
  type        = string
}

variable "worker_ip" {
  description = "Stable private IP of the Talos worker node."
  type        = string
}

variable "control_plane_domain_id" {
  description = "Libvirt domain ID used to ensure the control-plane VM exists before configuration apply."
  type        = string
}

variable "worker_domain_id" {
  description = "Libvirt domain ID used to ensure the worker VM exists before configuration apply."
  type        = string
}

variable "system_disk_generation" {
  description = "Opaque value that changes when the Libvirt system disk is replaced."
  type        = string
}

variable "worker_system_disk_generation" {
  description = "Opaque value that changes when the Libvirt worker system disk is replaced."
  type        = string
}

variable "talos_version" {
  type = string
}

variable "talos_install_disk" {
  description = "Block device on each VM where Talos should install."
  type        = string
}

variable "registry_mirror_enabled" {
  description = "Route factory.talos.dev, ghcr.io, and registry.k8s.io pulls through the local OCI registry."
  type        = bool
}

variable "registry_endpoint" {
  description = "Host and port of the local OCI registry, without a URL scheme."
  type        = string
}

variable "registry_username" {
  description = "Local OCI registry authentication username."
  type        = string
  sensitive   = true
}

variable "registry_password" {
  description = "Local OCI registry authentication password."
  type        = string
  sensitive   = true
}

variable "registry_ca_pem" {
  description = "PEM-encoded CA certificate used to verify the local OCI registry."
  type        = string
  sensitive   = true
}
