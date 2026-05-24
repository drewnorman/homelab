terraform {
  required_version = ">= 1.8.0"

  backend "gcs" {
    # Supply the bucket with -backend-config during init.
    prefix = "homelab/prod"
  }

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.100"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.0"
    }
    tailscale = {
      source  = "tailscale/tailscale"
      version = "~> 0.28"
    }
  }
}
