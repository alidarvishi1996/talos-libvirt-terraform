locals {
  gateway_ip = var.network_gateway_ip
  prefix     = tonumber(split("/", var.network_cidr)[1])

  disk_capacities = {
    for name, node in var.nodes : name => node.system_disk_gib * 1024 * 1024 * 1024
  }
}

resource "libvirt_pool" "this" {
  name = var.storage_pool_name
  type = "dir"

  target = {
    path = var.storage_pool_path
  }
}

resource "libvirt_network" "this" {
  name      = var.network_name
  autostart = true

  forward = {
    mode = "nat"
  }

  ips = [{
    address = local.gateway_ip
    prefix  = local.prefix

    dhcp = {
      ranges = [{
        start = var.dhcp_start_ip
        end   = var.dhcp_end_ip
      }]
      # Node reservations are added incrementally with virsh net-update so
      # adding a node never forces replacement of the active Libvirt network.
      hosts = []
    }
  }]

  lifecycle {
    # Provider 0.9.9 forces replacement when the DHCP host list changes.
    ignore_changes = [ips[0].dhcp.hosts]
  }
}

resource "terraform_data" "talos_iso_source" {
  triggers_replace = var.iso_url
}

resource "terraform_data" "node_system_disk_spec" {
  for_each = var.nodes

  triggers_replace = {
    capacity_bytes = local.disk_capacities[each.key]
    format         = "qcow2"
  }
}

resource "libvirt_volume" "talos_iso" {
  name = "${var.bootstrap_control_plane}-talos.iso"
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

resource "libvirt_volume" "node_system_disk" {
  for_each = var.nodes

  name     = "${each.key}-system.qcow2"
  pool     = libvirt_pool.this.name
  capacity = local.disk_capacities[each.key]

  lifecycle {
    # Libvirt storage volumes are immutable. Recreate this volume whenever its
    # capacity or format changes instead of asking the provider to update it.
    replace_triggered_by = [terraform_data.node_system_disk_spec[each.key]]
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

resource "terraform_data" "node_dhcp_reservation" {
  for_each = var.nodes

  triggers_replace = {
    network_name = libvirt_network.this.name
    libvirt_uri  = var.libvirt_uri
    mac          = each.value.mac_address
    ip           = each.value.ip
    hostname     = each.key
  }

  provisioner "local-exec" {
    command = "bash \"${path.root}/scripts/manage-libvirt-dhcp-host.sh\" ensure"

    environment = {
      LIBVIRT_URI     = self.triggers_replace.libvirt_uri
      LIBVIRT_NETWORK = self.triggers_replace.network_name
      NODE_MAC        = self.triggers_replace.mac
      NODE_IP         = self.triggers_replace.ip
      NODE_NAME       = self.triggers_replace.hostname
    }
  }

  provisioner "local-exec" {
    when    = destroy
    command = "bash \"${path.root}/scripts/manage-libvirt-dhcp-host.sh\" remove"

    environment = {
      LIBVIRT_URI     = self.triggers_replace.libvirt_uri
      LIBVIRT_NETWORK = self.triggers_replace.network_name
      NODE_MAC        = self.triggers_replace.mac
      NODE_IP         = self.triggers_replace.ip
      NODE_NAME       = self.triggers_replace.hostname
    }
  }
}

resource "libvirt_domain" "node" {
  for_each = var.nodes

  name        = each.key
  type        = "kvm"
  memory      = each.value.memory_mib
  memory_unit = "MiB"
  vcpu        = each.value.vcpu

  # Talos' amd64 userspace requires x86-64-v2 CPU features.
  cpu = {
    mode = "host-passthrough"
  }

  running   = true
  autostart = true

  depends_on = [terraform_data.node_dhcp_reservation]

  lifecycle {
    # Undefine the guest before replacing either attached volume.
    replace_triggered_by = [
      libvirt_volume.talos_iso,
      libvirt_volume.node_system_disk[each.key],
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
            # Explicit paths let Ubuntu's virt-aa-helper include the volume
            # in the VM's per-domain AppArmor profile.
            file = libvirt_volume.node_system_disk[each.key].path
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
        address = each.value.mac_address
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

# Preserve the currently deployed two-node VM and disk state while moving the
# resources into maps keyed by the node names in the local tfvars.
moved {
  from = terraform_data.system_disk_spec
  to   = terraform_data.node_system_disk_spec["master01"]
}

moved {
  from = terraform_data.worker_system_disk_spec
  to   = terraform_data.node_system_disk_spec["worker01"]
}

moved {
  from = libvirt_volume.system_disk
  to   = libvirt_volume.node_system_disk["master01"]
}

moved {
  from = libvirt_volume.worker_system_disk
  to   = libvirt_volume.node_system_disk["worker01"]
}

moved {
  from = libvirt_domain.this
  to   = libvirt_domain.node["master01"]
}

moved {
  from = libvirt_domain.worker
  to   = libvirt_domain.node["worker01"]
}

moved {
  from = terraform_data.worker_dhcp_reservation
  to   = terraform_data.node_dhcp_reservation["worker01"]
}
