output "node_ip" {
  description = "Reserved private IP address of the Talos control-plane node."
  value       = module.libvirt.node_ip
}

output "control_plane_name" {
  description = "Talos hostname and Libvirt domain name of the control-plane node."
  value       = var.control_plane_name
}

output "worker_node_ip" {
  description = "Reserved private IP address of the Talos worker node."
  value       = module.libvirt.worker_node_ip
}

output "worker_name" {
  description = "Talos hostname and Libvirt domain name of the worker node."
  value       = var.worker_name
}

output "cluster_name" {
  description = "Kubernetes cluster name."
  value       = var.cluster_name
}

output "network_name" {
  description = "Name of the private Libvirt network."
  value       = var.network_name
}

output "network_gateway_ip" {
  description = "Gateway and optional local registry bind address calculated from the network CIDR and host offset."
  value       = local.network_gateway_ip
}

output "registry_endpoint" {
  description = "Local OCI registry endpoint calculated from the network gateway and registry port."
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
  description = "Talos Image Factory installer image used by the nodes."
  value       = module.talos_image.installer_image
}
