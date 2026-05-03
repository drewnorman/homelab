terraform {
  required_version = ">= 1.8.0"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.100"
    }
    porkbun = {
      source  = "kyswtn/porkbun"
      version = "~> 0.1.3"
    }
  }
}
