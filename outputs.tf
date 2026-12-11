output "control_plane_nodes" {
  description = "Control-plane hostnames and reserved IP addresses."
  value       = module.libvirt.control_plane_ips
}

output "worker_nodes" {
  description = "Worker hostnames and reserved IP addresses."
  value       = module.libvirt.worker_ips
}

output "node_ips" {
  description = "All Talos node IPs keyed by hostname."
  value       = module.libvirt.node_ips
}

output "node_names" {
  description = "All Libvirt domain names in startup order-independent form."
  value       = module.libvirt.node_names
}

output "control_plane_names" {
  description = "All control-plane Libvirt domain names."
  value       = module.libvirt.control_plane_names
}

output "worker_names" {
  description = "All worker Libvirt domain names."
  value       = module.libvirt.worker_names
}

# Keep the original single-node outputs as aliases for existing shell commands.
output "control_plane_name" {
  description = "Bootstrap control-plane name (compatibility alias)."
  value       = var.bootstrap_control_plane
}

output "node_ip" {
  description = "Bootstrap control-plane IP (compatibility alias)."
  value       = local.bootstrap_ip
}

output "worker_name" {
  description = "First worker name in sorted order, or null if no workers are configured."
  value       = try(sort(keys(var.workers))[0], null)
}

output "worker_node_ip" {
  description = "First worker IP in sorted order, or null if no workers are configured."
  value       = try(module.libvirt.worker_ips[sort(keys(var.workers))[0]], null)
}

output "cluster_name" {
  description = "Kubernetes cluster name."
  value       = var.cluster_name
}

output "cluster_domain" {
  description = "Kubernetes DNS domain."
  value       = var.cluster_domain
}

output "cluster_api_endpoint" {
  description = "Stable Kubernetes API URL used by all nodes."
  value       = local.cluster_api_endpoint
}

output "haproxy_enabled" {
  description = "Whether this configuration generates a local HAProxy setup for the Kubernetes API."
  value       = var.haproxy_enabled
}

output "haproxy_bind_address" {
  description = "Local HAProxy bind address, or null when local HAProxy is disabled."
  value       = var.haproxy_enabled ? local.haproxy_bind_address : null
}

output "haproxy_port" {
  description = "Local HAProxy frontend port."
  value       = var.haproxy_port
}

output "haproxy_balance_algorithm" {
  description = "Configured HAProxy backend balancing algorithm."
  value       = var.haproxy_balance_algorithm
}

output "haproxy_image" {
  description = "Container image configured for the local HAProxy service."
  value       = var.haproxy_image
}

output "pod_subnets" {
  description = "Kubernetes Pod network CIDRs."
  value       = var.pod_subnets
}

output "service_subnets" {
  description = "Kubernetes Service network CIDRs."
  value       = var.service_subnets
}

output "network_name" {
  description = "Name of the private Libvirt network."
  value       = var.network_name
}

output "network_gateway_ip" {
  description = "Libvirt gateway address calculated from the network CIDR and host offset; also the default mirror address when registry_mirror_endpoint is unset."
  value       = local.network_gateway_ip
}

output "registry_endpoint" {
  description = "OCI mirror endpoint selected by registry_mirror_endpoint or derived from the Libvirt gateway and registry_port."
  value       = local.registry_endpoint
}

output "libvirt_uri" {
  description = "Libvirt connection URI used by Terraform and the cluster helper script."
  value       = var.libvirt_uri
}

output "storage_pool_name" {
  description = "Name of the Libvirt storage pool managed by this configuration."
  value       = var.storage_pool_name
}

output "storage_pool_path" {
  description = "Host path used by the Libvirt storage pool."
  value       = var.storage_pool_path
}

output "kubeconfig" {
  description = "Admin kubeconfig returned by Talos. Protect this output as a secret."
  value       = module.talos_cluster.kubeconfig
  sensitive   = true
}

output "talosconfig" {
  description = "Talos client configuration for talosctl. Protect this output as a secret."
  value       = module.talos_cluster.talosconfig
  sensitive   = true
}

output "talos_version" {
  description = "Talos version selected for the node."
  value       = var.talos_version
}

output "kubernetes_version" {
  description = "Kubernetes version selected for the cluster."
  value       = var.kubernetes_version
}

output "installer_image" {
  description = "Talos installer image reference used by the nodes."
  value       = local.installer_image
}
