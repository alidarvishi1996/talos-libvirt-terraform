output "node_ips" {
  description = "Reserved IP addresses for all Talos nodes, keyed by hostname."
  value       = { for name, node in var.nodes : name => node.ip }
}

output "control_plane_ips" {
  description = "Reserved control-plane IP addresses keyed by hostname."
  value       = { for name, node in var.nodes : name => node.ip if node.role == "controlplane" }
}

output "worker_ips" {
  description = "Reserved worker IP addresses keyed by hostname."
  value       = { for name, node in var.nodes : name => node.ip if node.role == "worker" }
}

output "node_names" {
  description = "All Talos VM domain names."
  value       = sort(keys(var.nodes))
}

output "control_plane_names" {
  description = "Talos VM names assigned the control-plane role."
  value       = sort([for name, node in var.nodes : name if node.role == "controlplane"])
}

output "worker_names" {
  description = "Talos VM names assigned the worker role."
  value       = sort([for name, node in var.nodes : name if node.role == "worker"])
}

output "domain_ids" {
  description = "Libvirt domain IDs keyed by node hostname."
  value       = { for name, domain in libvirt_domain.node : name => domain.id }
}

output "system_disk_generations" {
  description = "Opaque values that change when a node's system disk is replaced."
  value       = { for name, spec in terraform_data.node_system_disk_spec : name => spec.id }
}

output "system_disk_paths" {
  description = "Host paths of the persistent Talos system disks keyed by node hostname."
  value       = { for name, disk in libvirt_volume.node_system_disk : name => disk.path }
}

output "network_name" {
  description = "Name of the private NAT network created for this cluster."
  value       = libvirt_network.this.name
}
