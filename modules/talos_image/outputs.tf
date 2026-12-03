output "iso_url" {
  description = "Official Talos Image Factory ISO URL."
  value       = data.talos_image_factory_urls.this.urls.iso
}

output "installer_image" {
  description = "Official Image Factory installer image used by Talos for the disk installation."
  value       = data.talos_image_factory_urls.this.urls.installer
}
