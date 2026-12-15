terraform {
  required_version = ">= 1.10"

  # Provisioned separately so tearing down the devnet cannot remove its state.
  backend "s3" {
    bucket = "logos-storage-terraform-state"
    key    = "devnet/terraform.tfstate"
    endpoints = {
      s3 = "https://fra1.digitaloceanspaces.com"
    }
    region                      = "us-east-1"
    use_lockfile                = true
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
  }

  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.40"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# Credentials are read from the environment, never committed:
#   - DIGITALOCEAN_ACCESS_TOKEN   (Droplets, firewall, SSH keys)
#   - SPACES_ACCESS_KEY_ID        (Spaces bucket + objects)
#   - SPACES_SECRET_ACCESS_KEY
# The Spaces key is created out-of-band (scripts/00-spaces-key.sh) and the
# resulting access-key/secret are passed in via the SPACES_* env vars.
provider "digitalocean" {}
