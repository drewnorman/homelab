terraform {
  required_version = ">= 1.8.0"

  backend "gcs" {
    # Supply the bucket with -backend-config during init.
    prefix = "homelab/openai/prod"
  }

  required_providers {
    openai = {
      source  = "registry.terraform.io/openai/openai"
      version = "~> 1.0.0"
    }
  }
}
