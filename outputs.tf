output "node_ip" {
  description = "Reserved private IP address of the Talos node."
  value       = module.libvirt.node_ip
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
