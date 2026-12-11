module "talos_image" {
  source = "./modules/talos_image"

  talos_platform = var.talos_platform
  talos_version  = var.talos_version
}

locals {
  network_gateway_ip = cidrhost(var.network_cidr, var.gateway_host_offset)
  dhcp_start_ip      = cidrhost(var.network_cidr, var.dhcp_start_host_offset)
  dhcp_end_ip        = cidrhost(var.network_cidr, var.dhcp_end_host_offset)
  registry_endpoint = coalesce(
    var.registry_mirror_endpoint,
    "${local.network_gateway_ip}:${var.registry_port}"
  )
  registry_ca_pem = var.registry_ca_file == null ? "" : file(var.registry_ca_file)

  control_plane_nodes = {
    for name, node in var.control_planes : name => merge(node, {
      ip   = cidrhost(var.network_cidr, node.host_offset)
      role = "controlplane"
    })
  }

  worker_nodes = {
    for name, node in var.workers : name => merge(node, {
      ip   = cidrhost(var.network_cidr, node.host_offset)
      role = "worker"
    })
  }

  nodes = merge(local.control_plane_nodes, local.worker_nodes)

  cluster_cidrs = concat([var.network_cidr], var.pod_subnets, var.service_subnets)
  cluster_cidr_ranges = [
    for cidr in local.cluster_cidrs : {
      start = sum([
        for octet_index, octet in split(".", cidrhost(cidr, 0)) :
        tonumber(octet) * pow(256, 3 - octet_index)
      ])
      end = sum([
        for octet_index, octet in split(".", cidrhost(cidr, 0)) :
        tonumber(octet) * pow(256, 3 - octet_index)
      ]) + pow(2, 32 - tonumber(split("/", cidr)[1])) - 1
    }
  ]
  cluster_cidrs_do_not_overlap = alltrue(flatten([
    for first_index, first in local.cluster_cidr_ranges : [
      for second_index, second in local.cluster_cidr_ranges :
      first_index >= second_index || first.end < second.start || second.end < first.start
    ]
  ]))

  bootstrap_ip         = local.control_plane_nodes[var.bootstrap_control_plane].ip
  haproxy_bind_address = coalesce(var.haproxy_bind_address, local.network_gateway_ip)
  cluster_api_endpoint = var.haproxy_enabled ? (
    "https://${local.haproxy_bind_address}:${var.haproxy_port}"
  ) : coalesce(var.cluster_api_endpoint, "https://${local.bootstrap_ip}:6443")
  talos_iso_url        = module.talos_image.iso_url
  installer_image      = module.talos_image.installer_image
  talos_iso_cache_file = "${path.root}/.cache/talos-${substr(sha256(local.talos_iso_url), 0, 16)}.iso"
  haproxy_config = var.haproxy_enabled ? templatefile("${path.module}/ops/haproxy/haproxy.cfg.tftpl", {
    bind_address      = local.haproxy_bind_address
    bind_port         = var.haproxy_port
    balance_algorithm = var.haproxy_balance_algorithm
    control_planes = [
      for name in sort(keys(local.control_plane_nodes)) : {
        name = name
        ip   = local.control_plane_nodes[name].ip
      }
    ]
  }) : ""
}

resource "terraform_data" "talos_iso_cache" {
  triggers_replace = local.talos_iso_url

  lifecycle {
    precondition {
      condition     = local.cluster_cidrs_do_not_overlap
      error_message = "The Libvirt, Pod, and Service IPv4 CIDR ranges must not overlap."
    }
  }

  provisioner "local-exec" {
    command = <<-EOT
      bash "${path.root}/scripts/cache-talos-iso.sh" \
        "$TALOS_ISO_URL" \
        "$TALOS_ISO_CACHE_FILE"
    EOT

    environment = {
      TALOS_ISO_URL        = local.talos_iso_url
      TALOS_ISO_CACHE_FILE = local.talos_iso_cache_file
    }
  }
}

module "libvirt" {
  source = "./modules/libvirt"

  bootstrap_control_plane = var.bootstrap_control_plane
  cluster_name            = var.cluster_name
  dhcp_end_ip             = local.dhcp_end_ip
  dhcp_start_ip           = local.dhcp_start_ip
  iso_url                 = local.talos_iso_cache_file
  libvirt_uri             = var.libvirt_uri
  network_cidr            = var.network_cidr
  network_gateway_ip      = local.network_gateway_ip
  network_name            = var.network_name
  nodes                   = local.nodes
  qemu_gid                = var.qemu_gid
  qemu_uid                = var.qemu_uid
  storage_pool_name       = var.storage_pool_name
  storage_pool_path       = var.storage_pool_path

  depends_on = [terraform_data.talos_iso_cache]
}

module "talos_cluster" {
  source = "./modules/talos_cluster"

  bootstrap_control_plane = var.bootstrap_control_plane
  cluster_api_endpoint    = local.cluster_api_endpoint
  cluster_domain          = var.cluster_domain
  cluster_name            = var.cluster_name
  control_plane_nodes = {
    for name, node in local.control_plane_nodes : name => {
      ip                     = node.ip
      domain_id              = module.libvirt.domain_ids[name]
      system_disk_generation = module.libvirt.system_disk_generations[name]
    }
  }
  installer_image         = local.installer_image
  kubernetes_version      = var.kubernetes_version
  ntp_servers             = var.ntp_servers
  pod_subnets             = var.pod_subnets
  registry_endpoint       = local.registry_endpoint
  registry_mirror_sources = var.registry_mirror_sources
  registry_ca_pem         = var.registry_mirror_enabled ? local.registry_ca_pem : ""
  registry_mirror_enabled = var.registry_mirror_enabled
  registry_password       = var.registry_password
  registry_username       = var.registry_username
  service_subnets         = var.service_subnets
  talos_install_disk      = var.talos_install_disk
  talos_version           = var.talos_version
  worker_nodes = {
    for name, node in local.worker_nodes : name => {
      ip                     = node.ip
      domain_id              = module.libvirt.domain_ids[name]
      system_disk_generation = module.libvirt.system_disk_generations[name]
    }
  }
  allow_scheduling_on_control_planes = var.allow_scheduling_on_control_planes

  depends_on = [terraform_data.haproxy]
}

resource "terraform_data" "haproxy" {
  count = var.haproxy_enabled ? 1 : 0

  input = {
    project_root = path.module
    image        = var.haproxy_image
  }

  triggers_replace = [sha256(jsonencode({ config = local.haproxy_config, image = var.haproxy_image }))]

  provisioner "local-exec" {
    command = "bash \"${path.module}/scripts/haproxy.sh\" provision"

    environment = {
      HAPROXY_CONFIG_B64 = base64encode(local.haproxy_config)
      HAPROXY_IMAGE      = var.haproxy_image
      HAPROXY_PROJECT    = "talos-kubernetes-api"
    }
  }

  provisioner "local-exec" {
    when    = destroy
    command = "bash \"${self.input.project_root}/scripts/haproxy.sh\" down"

    environment = {
      HAPROXY_IMAGE   = self.input.image
      HAPROXY_PROJECT = "talos-kubernetes-api"
    }
  }

  depends_on = [module.libvirt]
}
