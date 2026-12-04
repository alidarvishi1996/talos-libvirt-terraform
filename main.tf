module "talos_image" {
  source = "./modules/talos_image"

  talos_platform = var.talos_platform
  talos_version  = var.talos_version
}

locals {
  network_gateway_ip = cidrhost(var.network_cidr, var.gateway_host_offset)
  control_plane_ip   = cidrhost(var.network_cidr, var.control_plane_host_offset)
  worker_ip          = cidrhost(var.network_cidr, var.worker_host_offset)
  dhcp_start_ip      = cidrhost(var.network_cidr, var.dhcp_start_host_offset)
  dhcp_end_ip        = cidrhost(var.network_cidr, var.dhcp_end_host_offset)
  registry_endpoint  = "${local.network_gateway_ip}:${var.registry_port}"

  # Keep a reusable copy outside the Libvirt pool so `terraform destroy` does
  # not remove the downloaded ISO. A changed source URL gets a new cache file.
  talos_iso_cache_file = "${path.root}/.cache/talos-${substr(sha256(module.talos_image.iso_url), 0, 16)}.iso"
}

resource "terraform_data" "talos_iso_cache" {
  triggers_replace = module.talos_image.iso_url

  provisioner "local-exec" {
    command = <<-EOT
      bash "${path.root}/scripts/cache-talos-iso.sh" \
        "$TALOS_ISO_URL" \
        "$TALOS_ISO_CACHE_FILE"
    EOT

    environment = {
      TALOS_ISO_URL        = module.talos_image.iso_url
      TALOS_ISO_CACHE_FILE = local.talos_iso_cache_file
    }
  }
}

module "libvirt" {
  source = "./modules/libvirt"

  control_plane_name            = var.control_plane_name
  control_plane_ip              = local.control_plane_ip
  control_plane_memory_mib      = var.control_plane_memory_mib
  control_plane_system_disk_gib = var.control_plane_system_disk_gib
  control_plane_vcpu            = var.control_plane_vcpu
  control_plane_vm_mac_address  = var.control_plane_vm_mac_address
  dhcp_end_ip                   = local.dhcp_end_ip
  dhcp_start_ip                 = local.dhcp_start_ip
  iso_url                       = local.talos_iso_cache_file
  libvirt_uri                   = var.libvirt_uri
  network_cidr                  = var.network_cidr
  network_gateway_ip            = local.network_gateway_ip
  network_name                  = var.network_name
  qemu_gid                      = var.qemu_gid
  qemu_uid                      = var.qemu_uid
  storage_pool_name             = var.storage_pool_name
  storage_pool_path             = var.storage_pool_path
  worker_ip                     = local.worker_ip
  worker_memory_mib             = var.worker_memory_mib
  worker_name                   = var.worker_name
  worker_system_disk_gib        = var.worker_system_disk_gib
  worker_vcpu                   = var.worker_vcpu
  worker_vm_mac_address         = var.worker_vm_mac_address

  depends_on = [terraform_data.talos_iso_cache]
}

module "talos_cluster" {
  source = "./modules/talos_cluster"

  cluster_name                  = var.cluster_name
  control_plane_name            = var.control_plane_name
  installer_image               = module.talos_image.installer_image
  kubernetes_version            = var.kubernetes_version
  node_ip                       = module.libvirt.node_ip
  talos_install_disk            = var.talos_install_disk
  worker_ip                     = module.libvirt.worker_node_ip
  worker_name                   = var.worker_name
  control_plane_domain_id       = module.libvirt.domain_id
  worker_domain_id              = module.libvirt.worker_domain_id
  system_disk_generation        = module.libvirt.system_disk_generation
  worker_system_disk_generation = module.libvirt.worker_system_disk_generation
  talos_version                 = var.talos_version
  registry_mirror_enabled       = var.registry_mirror_enabled
  registry_endpoint             = local.registry_endpoint
  registry_username             = var.registry_username
  registry_password             = var.registry_password
  registry_ca_pem               = var.registry_mirror_enabled ? file(var.registry_ca_file) : ""
}
