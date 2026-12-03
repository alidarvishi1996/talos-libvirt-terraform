output "node_ip" {
  description = "Reserved private IP address of the Talos control-plane node."
  value       = module.libvirt.node_ip
}

output "worker_node_ip" {
  description = "Reserved private IP address of the Talos worker node."
  value       = module.libvirt.worker_node_ip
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
