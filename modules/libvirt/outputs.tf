output "node_ip" {
  description = "Stable DHCP reservation for the Talos node."
  value       = local.node_ip
}

output "network_name" {
  description = "Name of the private NAT network created for this cluster."
  value       = libvirt_network.this.name
}

output "domain_name" {
  description = "Libvirt domain name of the Talos VM."
  value       = libvirt_domain.this.name
}

output "system_disk_path" {
  description = "Host path of the persistent Talos system disk."
  value       = libvirt_volume.system_disk.path
}

output "system_disk_generation" {
  description = "Changes when the system disk specification is replaced."
  value       = terraform_data.system_disk_spec.id
}
