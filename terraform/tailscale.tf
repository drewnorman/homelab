resource "tailscale_tailnet_key" "core" {
  count = var.enable_tailscale_management ? 1 : 0

  reusable      = var.tailscale_auth_key_reusable
  ephemeral     = false
  preauthorized = var.tailscale_auth_key_preauthorized
  expiry        = var.tailscale_auth_key_expiry_seconds
  description   = "${var.homelab_name}-core provisioning key"
}

resource "tailscale_dns_preferences" "magic_dns" {
  count = var.enable_tailscale_management ? 1 : 0

  magic_dns = true
}

resource "tailscale_dns_split_nameservers" "homelab" {
  count = var.enable_tailscale_management ? 1 : 0

  domain      = var.search_domain
  nameservers = [var.tailscale_split_dns_nameserver_ip]

  lifecycle {
    precondition {
      condition     = var.tailscale_split_dns_nameserver_ip != null && var.tailscale_split_dns_nameserver_ip != ""
      error_message = "Set the current split-DNS nameserver in your private tfvars before enabling Tailscale management."
    }
  }
}

data "tailscale_device" "core" {
  count = var.enable_tailscale_management && local.tailscale_core_device_management_enabled ? 1 : 0

  hostname = local.core_vm.hostname
  wait_for = "120s"
}

resource "tailscale_device_subnet_routes" "core" {
  count = var.enable_tailscale_management && local.tailscale_core_device_management_enabled ? 1 : 0

  device_id = data.tailscale_device.core[0].node_id
  routes    = distinct(var.tailscale_core_routes)

  lifecycle {
    precondition {
      condition     = length(var.tailscale_core_routes) > 0
      error_message = "Set the currently approved lab-core routes in your private tfvars before enabling device management."
    }
  }
}

resource "tailscale_device_key" "core" {
  count = var.enable_tailscale_management && local.tailscale_core_device_management_enabled ? 1 : 0

  device_id           = data.tailscale_device.core[0].node_id
  key_expiry_disabled = true
}
