resource "talos_machine_secrets" "this" {
  talos_version = var.talos_version
}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = [var.node_ip]
  nodes                = [var.node_ip]
}

data "talos_machine_configuration" "control_plane" {
  cluster_name       = var.cluster_name
  machine_type       = "controlplane"
  cluster_endpoint   = "https://${var.node_ip}:6443"
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  config_patches = [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "UnattendedInstallConfig"

      installer = {
        image = var.installer_image
      }

      provisioning = {
        diskSelector = {
          match = "disk.dev_path == \"/dev/vda\""
        }
      }
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeNodeConfig"

      taints = {
        "node-role.kubernetes.io/control-plane" = {
          "$patch" = "delete"
        }
      }
    })
  ]
}

resource "talos_machine_configuration_apply" "this" {
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.control_plane.machine_configuration
  node                        = var.node_ip
  endpoint                    = var.node_ip
  apply_mode                  = "auto"

  lifecycle {
    # A recreated system disk boots into Talos maintenance mode, so apply the
    # machine configuration again before attempting cluster bootstrap.
    replace_triggered_by = [terraform_data.system_disk_generation]
  }

  timeouts = {
    create = "15m"
    update = "15m"
  }
}

resource "terraform_data" "system_disk_generation" {
  triggers_replace = var.system_disk_generation
}

resource "talos_machine_bootstrap" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = var.node_ip
  endpoint             = var.node_ip

  lifecycle {
    # A new empty system disk is a new Talos installation and needs a fresh
    # Kubernetes bootstrap even though the node address and secrets are stable.
    replace_triggered_by = [terraform_data.system_disk_generation]
  }

  depends_on = [talos_machine_configuration_apply.this]

  timeouts = {
    create = "15m"
  }
}

data "talos_cluster_health" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = [var.node_ip]
  control_plane_nodes  = [var.node_ip]

  depends_on = [talos_machine_bootstrap.this]

  timeouts = {
    read = "20m"
  }
}

resource "talos_cluster_kubeconfig" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = var.node_ip
  endpoint             = var.node_ip

  depends_on = [data.talos_cluster_health.this]

  timeouts = {
    create = "10m"
    update = "10m"
  }
}
