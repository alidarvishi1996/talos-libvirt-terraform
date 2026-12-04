# Route boot output to the VM's serial port so Talos can be diagnosed headlessly.
resource "talos_image_factory_schematic" "this" {
  schematic = yamlencode({
    customization = {
      extraKernelArgs = [
        "earlyprintk=ttyS0",
        "console=ttyS0",
      ]
    }
  })
}

data "talos_image_factory_urls" "this" {
  talos_version = var.talos_version
  schematic_id  = talos_image_factory_schematic.this.id
  platform      = var.talos_platform
}
