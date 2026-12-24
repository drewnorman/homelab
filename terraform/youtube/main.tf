variable "project_id" {
  description = "Google Cloud project for the YouTube API key."
  type        = string
}

provider "google" {
  project               = var.project_id
  billing_project       = var.project_id
  user_project_override = true
}

resource "google_project_service" "api_keys" {
  project            = var.project_id
  service            = "apikeys.googleapis.com"
  disable_on_destroy = false
}

resource "google_project_service" "youtube" {
  project            = var.project_id
  service            = "youtube.googleapis.com"
  disable_on_destroy = false
}

resource "google_apikeys_key" "cat_tv" {
  project      = var.project_id
  name         = "homelab-cat-tv"
  display_name = "Homelab Cat TV"

  restrictions {
    api_targets {
      service = "youtube.googleapis.com"
    }
  }

  depends_on = [google_project_service.api_keys, google_project_service.youtube]

  lifecycle {
    prevent_destroy = true
  }
}
