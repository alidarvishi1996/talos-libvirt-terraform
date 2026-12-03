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

  cluster_name      = var.cluster_name
  iso_url           = local.talos_iso_cache_file
  memory_mib        = var.memory_mib
  network_cidr      = var.network_cidr
  qemu_gid          = var.qemu_gid
  qemu_uid          = var.qemu_uid
  storage_pool_name = var.storage_pool_name
  storage_pool_path = var.storage_pool_path
  system_disk_gib   = var.system_disk_gib
  vcpu              = var.vcpu
  vm_mac_address    = var.vm_mac_address

  depends_on = [terraform_data.talos_iso_cache]
}

module "talos_cluster" {
  source = "./modules/talos_cluster"

  cluster_name           = var.cluster_name
  installer_image        = module.talos_image.installer_image
  kubernetes_version     = var.kubernetes_version
  node_ip                = module.libvirt.node_ip
  system_disk_generation = module.libvirt.system_disk_generation
  talos_version          = var.talos_version

  depends_on = [module.libvirt]
}
