variable "cluster_name" {
  type = string
}

variable "cluster_domain" {
  description = "Kubernetes DNS domain configured on every Talos node."
  type        = string
}

variable "cluster_api_endpoint" {
  description = "Stable Kubernetes API URL shared by all nodes."
  type        = string
}

variable "allow_scheduling_on_control_planes" {
  description = "Whether to remove the default control-plane taint and allow workloads on control-plane nodes."
  type        = bool
}

variable "control_plane_nodes" {
  description = "Control-plane node endpoints and Libvirt identities keyed by node hostname."
  type = map(object({
    ip                     = string
    domain_id              = string
    system_disk_generation = string
  }))
}

variable "worker_nodes" {
  description = "Worker node endpoints and Libvirt identities keyed by node hostname."
  type = map(object({
    ip                     = string
    domain_id              = string
    system_disk_generation = string
  }))
}

variable "bootstrap_control_plane" {
  description = "Control-plane key that initializes the cluster."
  type        = string
}

variable "installer_image" {
  description = "Talos Image Factory installer image used to install Talos to the VM disk."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes release baked into the generated Talos machine configuration."
  type        = string
}

variable "ntp_servers" {
  description = "Explicit NTP servers Talos nodes must reach before starting etcd."
  type        = list(string)
}

variable "pod_subnets" {
  description = "Kubernetes Pod network CIDRs."
  type        = list(string)
}

variable "service_subnets" {
  description = "Kubernetes Service network CIDRs."
  type        = list(string)
}

variable "talos_version" {
  type = string
}

variable "talos_install_disk" {
  description = "Block device on each VM where Talos should install."
  type        = string
}

variable "registry_mirror_enabled" {
  description = "Route factory.talos.dev, ghcr.io, registry.k8s.io, docker.io, and quay.io pulls through the local OCI registry."
  type        = bool
}

variable "registry_endpoint" {
  description = "Host and optional port of the OCI mirror endpoint, without a URL scheme."
  type        = string
}

variable "registry_mirror_sources" {
  description = "Upstream registry hosts redirected to the OCI mirror endpoint."
  type        = set(string)
}

variable "registry_username" {
  description = "Optional OCI mirror authentication username."
  type        = string
  sensitive   = true
  default     = null
}

variable "registry_password" {
  description = "Optional OCI mirror authentication password."
  type        = string
  sensitive   = true
  default     = null
}

variable "registry_ca_pem" {
  description = "Optional PEM-encoded CA certificate used to verify the OCI mirror endpoint."
  type        = string
  sensitive   = true
}
