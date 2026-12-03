locals {
  gateway_ip                        = cidrhost(var.network_cidr, 1)
  node_ip                           = cidrhost(var.network_cidr, 10)
  worker_node_ip                    = cidrhost(var.network_cidr, 11)
  dhcp_start                        = cidrhost(var.network_cidr, 100)
  dhcp_end                          = cidrhost(var.network_cidr, 200)
  prefix                            = tonumber(split("/", var.network_cidr)[1])
  system_disk_capacity_bytes        = var.system_disk_gib * 1024 * 1024 * 1024
  worker_system_disk_capacity_bytes = var.worker_system_disk_gib * 1024 * 1024 * 1024
}

resource "libvirt_pool" "this" {
  name = var.storage_pool_name
  type = "dir"

  target = {
    path = var.storage_pool_path
  }
}

resource "libvirt_network" "this" {
  name      = "${var.cluster_name}-net"
  autostart = true

  forward = {
    mode = "nat"
  }

  ips = [{
    address = local.gateway_ip
    prefix  = local.prefix

    dhcp = {
      ranges = [{
        start = local.dhcp_start
        end   = local.dhcp_end
      }]

      hosts = [
        {
          mac  = var.vm_mac_address
          ip   = local.node_ip
          name = var.cluster_name
        }
      ]
    }
  }]

  lifecycle {
    # Provider 0.9.9 forces replacement when the DHCP host list changes.
    # The worker reservation is managed in-place with virsh net-update below.
    ignore_changes = [ips[0].dhcp.hosts]
  }
}

resource "terraform_data" "talos_iso_source" {
  triggers_replace = var.iso_url
}

resource "terraform_data" "system_disk_spec" {
  triggers_replace = {
    capacity_bytes = local.system_disk_capacity_bytes
    format         = "qcow2"
  }
}

resource "libvirt_volume" "talos_iso" {
  name = "${var.cluster_name}-talos.iso"
  pool = libvirt_pool.this.name

  lifecycle {
    replace_triggered_by = [terraform_data.talos_iso_source]
  }

  create = {
    content = {
      url = var.iso_url
    }
  }

  target = {
    format = {
      # libvirt identifies bootable ISO media as format "iso" on readback.
      type = "iso"
    }
    permissions = {
      owner = var.qemu_uid
      group = var.qemu_gid
      mode  = "0640"
    }
  }
}

resource "libvirt_volume" "system_disk" {
  name     = "${var.cluster_name}-system.qcow2"
  pool     = libvirt_pool.this.name
  capacity = local.system_disk_capacity_bytes

  lifecycle {
    # Libvirt storage volumes are immutable. Recreate this volume whenever its
    # capacity or format changes instead of asking the provider to update it.
    replace_triggered_by = [terraform_data.system_disk_spec]
  }

  target = {
    format = {
      type = "qcow2"
    }
    permissions = {
      owner = var.qemu_uid
      group = var.qemu_gid
      mode  = "0660"
    }
  }
}

resource "libvirt_domain" "this" {
  name        = var.cluster_name
  type        = "kvm"
  memory      = var.memory_mib
  memory_unit = "MiB"
  vcpu        = var.vcpu

  # Talos' amd64 userspace requires x86-64-v2 CPU features.
  cpu = {
    mode = "host-passthrough"
  }

  running   = true
  autostart = true

  lifecycle {
    # Undefine the guest before replacing either attached volume.
    replace_triggered_by = [
      libvirt_volume.talos_iso,
      libvirt_volume.system_disk,
    ]
  }

  os = {
    type = "hvm"
  }

  devices = {
    serials = [{
      target = {
        type = "isa-serial"
        port = 0
      }
    }]

    consoles = [{
      target = {
        type = "serial"
        port = 0
      }
    }]

    disks = [
      {
        device = "disk"
        driver = {
          name = "qemu"
          type = "qcow2"
        }
        source = {
          # Use explicit host paths so Ubuntu's virt-aa-helper can include
          # the volume in the VM's per-domain AppArmor profile.
          file = {
            file = libvirt_volume.system_disk.path
          }
        }
        target = {
          dev = "vda"
          bus = "virtio"
        }
        boot = {
          order = 1
        }
      },
      {
        device = "cdrom"
        source = {
          file = {
            file = libvirt_volume.talos_iso.path
          }
        }
        target = {
          dev = "hda"
          bus = "ide"
        }
        boot = {
          order = 2
        }
      }
    ]

    interfaces = [{
      type = "network"
      source = {
        network = {
          network = libvirt_network.this.name
        }
      }
      model = {
        type = "virtio"
      }
      mac = {
        address = var.vm_mac_address
      }
    }]

    rngs = [{
      model = "virtio"
      backend = {
        random = "/dev/urandom"
      }
    }]
  }
}

resource "terraform_data" "worker_system_disk_spec" {
  triggers_replace = {
    capacity_bytes = local.worker_system_disk_capacity_bytes
    format         = "qcow2"
  }
}

resource "libvirt_volume" "worker_system_disk" {
  name     = "${var.cluster_name}-worker-system.qcow2"
  pool     = libvirt_pool.this.name
  capacity = local.worker_system_disk_capacity_bytes

  lifecycle {
    replace_triggered_by = [terraform_data.worker_system_disk_spec]
  }

  target = {
    format = {
      type = "qcow2"
    }
    permissions = {
      owner = var.qemu_uid
      group = var.qemu_gid
      mode  = "0660"
    }
  }
}

resource "libvirt_domain" "worker" {
  name        = "${var.cluster_name}-worker"
  type        = "kvm"
  memory      = var.worker_memory_mib
  memory_unit = "MiB"
  vcpu        = var.worker_vcpu

  cpu = {
    mode = "host-passthrough"
  }

  running   = true
  autostart = true

  depends_on = [terraform_data.worker_dhcp_reservation]

  lifecycle {
    replace_triggered_by = [
      libvirt_volume.talos_iso,
      libvirt_volume.worker_system_disk,
    ]
  }

  os = {
    type = "hvm"
  }

  devices = {
    serials = [{
      target = {
        type = "isa-serial"
        port = 0
      }
    }]

    consoles = [{
      target = {
        type = "serial"
        port = 0
      }
    }]

    disks = [
      {
        device = "disk"
        driver = {
          name = "qemu"
          type = "qcow2"
        }
        source = {
          file = {
            file = libvirt_volume.worker_system_disk.path
          }
        }
        target = {
          dev = "vda"
          bus = "virtio"
        }
        boot = {
          order = 1
        }
      },
      {
        device = "cdrom"
        source = {
          file = {
            file = libvirt_volume.talos_iso.path
          }
        }
        target = {
          dev = "hda"
          bus = "ide"
        }
        boot = {
          order = 2
        }
      }
    ]

    interfaces = [{
      type = "network"
      source = {
        network = {
          network = libvirt_network.this.name
        }
      }
      model = {
        type = "virtio"
      }
      mac = {
        address = var.worker_vm_mac_address
      }
    }]

    rngs = [{
      model = "virtio"
      backend = {
        random = "/dev/urandom"
      }
    }]
  }
}

resource "terraform_data" "worker_dhcp_reservation" {
  triggers_replace = {
    network_name = libvirt_network.this.name
    libvirt_uri  = var.libvirt_uri
    mac          = var.worker_vm_mac_address
    ip           = local.worker_node_ip
    hostname     = "${var.cluster_name}-worker"
  }

  provisioner "local-exec" {
    command = "bash \"${path.root}/scripts/manage-libvirt-dhcp-host.sh\" ensure"

    environment = {
      LIBVIRT_URI     = self.triggers_replace.libvirt_uri
      LIBVIRT_NETWORK = self.triggers_replace.network_name
      WORKER_MAC      = self.triggers_replace.mac
      WORKER_IP       = self.triggers_replace.ip
      WORKER_NAME     = self.triggers_replace.hostname
    }
  }

  provisioner "local-exec" {
    when    = destroy
    command = "bash \"${path.root}/scripts/manage-libvirt-dhcp-host.sh\" remove"

    environment = {
      LIBVIRT_URI     = self.triggers_replace.libvirt_uri
      LIBVIRT_NETWORK = self.triggers_replace.network_name
      WORKER_MAC      = self.triggers_replace.mac
      WORKER_IP       = self.triggers_replace.ip
      WORKER_NAME     = self.triggers_replace.hostname
    }
  }
}
