resource "talos_machine_secrets" "this" {
  talos_version = var.talos_version
}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = [var.node_ip]
  nodes                = [var.node_ip, var.worker_ip]
}

data "talos_machine_configuration" "control_plane" {
  cluster_name       = var.cluster_name
  machine_type       = "controlplane"
  cluster_endpoint   = "https://${var.node_ip}:6443"
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  config_patches = concat(
    [
      yamlencode({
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
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "KubeNodeConfig"

        taints = {
          "node-role.kubernetes.io/control-plane" = {
            "$patch" = "delete"
          }
        }
      }),
      # The generated config already has a HostnameConfig with `auto` set.
      # Remove it before adding a static hostname; Talos rejects both fields
      # in the same HostnameConfig document.
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        "$patch"   = "delete"
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        hostname   = var.control_plane_name
      })
    ],
    var.registry_mirror_enabled ? [
      yamlencode({
        machine = {
          registries = {
            mirrors = {
              "factory.talos.dev" = {
                endpoints    = ["https://${var.registry_endpoint}"]
                skipFallback = true
              }
              "ghcr.io" = {
                endpoints    = ["https://${var.registry_endpoint}"]
                skipFallback = true
              }
              "registry.k8s.io" = {
                endpoints    = ["https://${var.registry_endpoint}"]
                skipFallback = true
              }
            }
            config = {
              "${var.registry_endpoint}" = {
                tls = {
                  ca = base64encode(var.registry_ca_pem)
                }
                auth = {
                  username = var.registry_username
                  password = var.registry_password
                }
              }
            }
          }
        }
      })
    ] : []
  )
}

resource "terraform_data" "control_plane_domain_ready" {
  input = var.control_plane_domain_id
}

resource "talos_machine_configuration_apply" "this" {
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.control_plane.machine_configuration
  node                        = var.node_ip
  endpoint                    = var.node_ip
  apply_mode                  = "auto"

  depends_on = [terraform_data.control_plane_domain_ready]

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

data "talos_machine_configuration" "worker" {
  cluster_name       = var.cluster_name
  machine_type       = "worker"
  cluster_endpoint   = "https://${var.node_ip}:6443"
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  config_patches = concat(
    [
      yamlencode({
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
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        "$patch"   = "delete"
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        hostname   = var.worker_name
      })
    ],
    var.registry_mirror_enabled ? [
      yamlencode({
        machine = {
          registries = {
            mirrors = {
              "factory.talos.dev" = {
                endpoints    = ["https://${var.registry_endpoint}"]
                skipFallback = true
              }
              "ghcr.io" = {
                endpoints    = ["https://${var.registry_endpoint}"]
                skipFallback = true
              }
              "registry.k8s.io" = {
                endpoints    = ["https://${var.registry_endpoint}"]
                skipFallback = true
              }
            }
            config = {
              "${var.registry_endpoint}" = {
                tls = {
                  ca = base64encode(var.registry_ca_pem)
                }
                auth = {
                  username = var.registry_username
                  password = var.registry_password
                }
              }
            }
          }
        }
      })
    ] : []
  )
}

resource "terraform_data" "worker_system_disk_generation" {
  triggers_replace = var.worker_system_disk_generation
}

resource "terraform_data" "worker_domain_ready" {
  input = var.worker_domain_id
}

resource "talos_machine_configuration_apply" "worker" {
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.worker.machine_configuration
  node                        = var.worker_ip
  endpoint                    = var.worker_ip
  apply_mode                  = "auto"

  lifecycle {
    # A recreated worker disk is a fresh Talos installation; reapply the
    # worker configuration so it rejoins the existing cluster without bootstrap.
    replace_triggered_by = [terraform_data.worker_system_disk_generation]
  }

  depends_on = [
    talos_machine_bootstrap.this,
    terraform_data.worker_domain_ready,
  ]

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
  worker_nodes         = [var.worker_ip]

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
  node                 = var.node_ip
  endpoint             = var.node_ip

  depends_on = [data.talos_cluster_health.this]

  timeouts = {
    create = "10m"
    update = "10m"
  }
}
