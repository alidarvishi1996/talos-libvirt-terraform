module "talos_image" {
  source = "./modules/talos_image"

  talos_version = var.talos_version
}

locals {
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

  cluster_name           = var.cluster_name
  libvirt_uri            = var.libvirt_uri
  iso_url                = local.talos_iso_cache_file
  memory_mib             = var.memory_mib
  network_cidr           = var.network_cidr
  qemu_gid               = var.qemu_gid
  qemu_uid               = var.qemu_uid
  storage_pool_name      = var.storage_pool_name
  storage_pool_path      = var.storage_pool_path
  system_disk_gib        = var.system_disk_gib
  vcpu                   = var.vcpu
  vm_mac_address         = var.vm_mac_address
  worker_memory_mib      = var.worker_memory_mib
  worker_system_disk_gib = var.worker_system_disk_gib
  worker_vcpu            = var.worker_vcpu
  worker_vm_mac_address  = var.worker_vm_mac_address

  depends_on = [terraform_data.talos_iso_cache]
}

module "talos_cluster" {
  source = "./modules/talos_cluster"

  cluster_name                  = var.cluster_name
  installer_image               = module.talos_image.installer_image
  kubernetes_version            = var.kubernetes_version
  node_ip                       = module.libvirt.node_ip
  worker_ip                     = module.libvirt.worker_node_ip
  control_plane_domain_id       = module.libvirt.domain_id
  worker_domain_id              = module.libvirt.worker_domain_id
  system_disk_generation        = module.libvirt.system_disk_generation
  worker_system_disk_generation = module.libvirt.worker_system_disk_generation
  talos_version                 = var.talos_version
  registry_mirror_enabled       = var.registry_mirror_enabled
  registry_endpoint             = var.registry_endpoint
  registry_username             = var.registry_username
  registry_password             = var.registry_password
  registry_ca_pem               = var.registry_mirror_enabled ? file("${path.root}/${var.registry_ca_file}") : ""
}
