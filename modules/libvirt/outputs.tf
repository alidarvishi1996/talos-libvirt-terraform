output "node_ip" {
  description = "Stable DHCP reservation for the Talos node."
  value       = local.node_ip
}

output "worker_node_ip" {
  description = "Stable DHCP reservation for the Talos worker node."
  value       = local.worker_node_ip
}

output "network_name" {
  description = "Name of the private NAT network created for this cluster."
  value       = libvirt_network.this.name
}

output "domain_name" {
  description = "Libvirt domain name of the Talos control-plane VM."
  value       = libvirt_domain.this.name
}

output "domain_id" {
  description = "Libvirt ID of the Talos control-plane VM."
  value       = libvirt_domain.this.id
}

output "worker_domain_id" {
  description = "Libvirt ID of the Talos worker VM."
  value       = libvirt_domain.worker.id
}

output "system_disk_path" {
  description = "Host path of the persistent Talos system disk."
  value       = libvirt_volume.system_disk.path
}

output "system_disk_generation" {
  description = "Changes when the system disk specification is replaced."
  value       = terraform_data.system_disk_spec.id
}

output "worker_system_disk_generation" {
  description = "Changes when the worker system disk specification is replaced."
  value       = terraform_data.worker_system_disk_spec.id
}
