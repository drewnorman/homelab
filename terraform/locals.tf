locals {
  core_vm = {
    hostname = "${var.homelab_name}-core"
    ip       = var.core_vm_ip
    vm_id    = var.core_vm_id
  }

  tailscale_core_device_management_enabled = (
    var.enable_tailscale_core_device_management
  )
}
