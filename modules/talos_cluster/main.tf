locals {
  control_plane_ips = [
    for name in sort(keys(var.control_plane_nodes)) : var.control_plane_nodes[name].ip
  ]
  worker_ips = [
    for name in sort(keys(var.worker_nodes)) : var.worker_nodes[name].ip
  ]
  all_node_ips = concat(local.control_plane_ips, local.worker_ips)

  unattended_install_patch = yamlencode({
    apiVersion = "v1alpha1"
    kind       = "UnattendedInstallConfig"

    installer = {
      image = var.installer_image
    }

    provisioning = {
      diskSelector = {
        match = "disk.dev_path == \"${var.talos_install_disk}\""
      }
    }
  })

  cluster_network_patch = yamlencode({
    apiVersion     = "v1alpha1"
    kind           = "KubeNetworkConfig"
    dnsDomain      = var.cluster_domain
    podSubnets     = var.pod_subnets
    serviceSubnets = var.service_subnets
  })

  time_sync_patch = yamlencode({
    machine = {
      time = {
        servers = var.ntp_servers
      }
    }
  })

  registry_mirror_patches = var.registry_mirror_enabled ? [
    yamlencode({
      machine = {
        registries = merge(
          {
            mirrors = {
              for source in var.registry_mirror_sources : source => {
                endpoints    = ["https://${var.registry_endpoint}"]
                skipFallback = true
              }
            }
          },
          length(local.registry_endpoint_config) == 0 ? {} : {
            config = {
              (var.registry_endpoint) = local.registry_endpoint_config
            }
          }
        )
      }
    })
  ] : []

  registry_endpoint_config = merge(
    var.registry_ca_pem == "" ? {} : {
      tls = {
        ca = base64encode(var.registry_ca_pem)
      }
    },
    var.registry_username == null ? {} : {
      auth = {
        username = var.registry_username
        password = var.registry_password
      }
    }
  )
}

resource "talos_machine_secrets" "this" {
  talos_version = var.talos_version
}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = local.control_plane_ips
  nodes                = local.all_node_ips
}

data "talos_machine_configuration" "control_plane" {
  for_each = var.control_plane_nodes

  cluster_name       = var.cluster_name
  machine_type       = "controlplane"
  cluster_endpoint   = var.cluster_api_endpoint
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  config_patches = concat(
    [
      local.unattended_install_patch,
    ],
    var.allow_scheduling_on_control_planes ? [yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeNodeConfig"

      taints = {
        "node-role.kubernetes.io/control-plane" = {
          "$patch" = "delete"
        }
      }
    })] : [],
    [
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        "$patch"   = "delete"
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        hostname   = each.key
      }),
      local.cluster_network_patch,
      local.time_sync_patch,
    ],
    local.registry_mirror_patches
  )
}

data "talos_machine_configuration" "worker" {
  for_each = var.worker_nodes

  cluster_name       = var.cluster_name
  machine_type       = "worker"
  cluster_endpoint   = var.cluster_api_endpoint
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  config_patches = concat(
    [
      local.unattended_install_patch,
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        "$patch"   = "delete"
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        hostname   = each.key
      }),
      local.cluster_network_patch,
      local.time_sync_patch,
    ],
    local.registry_mirror_patches
  )
}

resource "terraform_data" "control_plane_domain_ready" {
  for_each = var.control_plane_nodes

  input = each.value.domain_id
}

resource "terraform_data" "worker_domain_ready" {
  for_each = var.worker_nodes

  input = each.value.domain_id
}

resource "terraform_data" "control_plane_disk_generation" {
  for_each = var.control_plane_nodes

  triggers_replace = each.value.system_disk_generation
}

resource "terraform_data" "worker_disk_generation" {
  for_each = var.worker_nodes

  triggers_replace = each.value.system_disk_generation
}

resource "talos_machine_configuration_apply" "control_plane" {
  for_each = var.control_plane_nodes

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.control_plane[each.key].machine_configuration
  node                        = each.value.ip
  endpoint                    = each.value.ip
  apply_mode                  = "auto"

  depends_on = [terraform_data.control_plane_domain_ready]

  lifecycle {
    # A recreated disk boots into Talos maintenance mode, so apply its config again.
    replace_triggered_by = [terraform_data.control_plane_disk_generation[each.key]]
  }

  timeouts = {
    create = "15m"
    update = "15m"
  }
}

resource "talos_machine_configuration_apply" "worker" {
  for_each = var.worker_nodes

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.worker[each.key].machine_configuration
  node                        = each.value.ip
  endpoint                    = each.value.ip
  apply_mode                  = "auto"

  depends_on = [
    talos_machine_bootstrap.this,
    terraform_data.worker_domain_ready,
  ]

  lifecycle {
    # A recreated worker disk is a fresh Talos installation; reapply its config.
    replace_triggered_by = [terraform_data.worker_disk_generation[each.key]]
  }

  timeouts = {
    create = "15m"
    update = "15m"
  }
}

resource "talos_machine_bootstrap" "this" {
  for_each = {
    (var.bootstrap_control_plane) = var.control_plane_nodes[var.bootstrap_control_plane]
  }

  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = each.value.ip
  endpoint             = each.value.ip

  lifecycle {
    # Replacing the bootstrap node's disk means the cluster must be recreated.
    replace_triggered_by = [terraform_data.control_plane_disk_generation[each.key]]
  }

  depends_on = [talos_machine_configuration_apply.control_plane]

  timeouts = {
    create = "15m"
  }
}

data "talos_cluster_health" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = local.control_plane_ips
  control_plane_nodes  = local.control_plane_ips
  worker_nodes         = local.worker_ips

  depends_on = [
    talos_machine_bootstrap.this,
    talos_machine_configuration_apply.worker,
  ]

  timeouts = {
    read = "20m"
  }
}

resource "talos_cluster_kubeconfig" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = var.control_plane_nodes[var.bootstrap_control_plane].ip
  endpoint             = var.control_plane_nodes[var.bootstrap_control_plane].ip

  depends_on = [data.talos_cluster_health.this]

  timeouts = {
    create = "10m"
    update = "10m"
  }
}

# Preserve Terraform addresses for managed resources from the existing
# two-node installation. Data sources are intentionally re-read for each node.
moved {
  from = terraform_data.control_plane_domain_ready
  to   = terraform_data.control_plane_domain_ready["master01"]
}

moved {
  from = terraform_data.worker_domain_ready
  to   = terraform_data.worker_domain_ready["worker01"]
}

moved {
  from = terraform_data.system_disk_generation
  to   = terraform_data.control_plane_disk_generation["master01"]
}

moved {
  from = terraform_data.worker_system_disk_generation
  to   = terraform_data.worker_disk_generation["worker01"]
}

moved {
  from = talos_machine_configuration_apply.this
  to   = talos_machine_configuration_apply.control_plane["master01"]
}

moved {
  from = talos_machine_configuration_apply.worker
  to   = talos_machine_configuration_apply.worker["worker01"]
}

moved {
  from = talos_machine_bootstrap.this
  to   = talos_machine_bootstrap.this["master01"]
}
