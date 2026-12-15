locals {
  # Public-facing bucket name (fixed, no suffix).
  bucket = var.bucket_name
  # Scope the fleet firewall to this deployment as the node count grows.
  firewall_tag = "${var.name_prefix}-devnet-nodes"

  # Keep node indices stable across regions. Extra nodes use the default region.
  mp_regions = ["sfo3", "nyc3", "lon1", "ams3", "fra1", "blr1", "sgp1", "syd1"]
  rs_regions = ["tor1", "fra1", "syd1", "sfo2"]
  locations = {
    sfo3 = "US - San Francisco"
    sfo2 = "US - San Francisco"
    blr1 = "India - Bangalore"
    syd1 = "Australia - Sydney"
    nyc3 = "US - New York"
    lon1 = "UK - London"
    ams3 = "Netherlands - Amsterdam"
    sgp1 = "Singapore"
    tor1 = "Canada - Toronto"
    fra1 = "Germany - Frankfurt"
  }

  # Objects are namespaced under the version prefix, e.g. v0.4/tcp-sprs.json.
  key_prefix   = var.version_prefix == "" ? "" : "${var.version_prefix}/"
  tcp_spr_key  = "${local.key_prefix}tcp-sprs.txt"
  tcp_json_key = "${local.key_prefix}tcp-sprs.json"

  # Local artifact files (flat) that Ansible drops; uploaded under the prefixed keys above.
  artifacts = {
    tcp_txt  = "${path.module}/${var.artifacts_dir}/tcp-sprs.txt"
    tcp_json = "${path.module}/${var.artifacts_dir}/tcp-sprs.json"
  }
}

data "digitalocean_ssh_key" "default" {
  name = var.ssh_key_name
}

resource "digitalocean_droplet" "mp" {
  count    = var.node_count
  name     = "${var.name_prefix}-${count.index + 1}"
  image    = var.image
  size     = var.droplet_size
  region   = try(local.mp_regions[count.index], var.region)
  ssh_keys = [data.digitalocean_ssh_key.default.fingerprint]
  tags     = concat(var.tags, [local.firewall_tag])

  # Keep the disk size on compatible in-place resizes.
  resize_disk = false
}

# Regular Storage (RS) nodes discover network services after bootstrap.
resource "digitalocean_droplet" "rs" {
  count    = var.rs_node_count
  name     = "${var.rs_name_prefix}-${count.index + 1}"
  image    = var.image
  size     = var.droplet_size
  region   = try(local.rs_regions[count.index], var.region)
  ssh_keys = [data.digitalocean_ssh_key.default.fingerprint]
  tags     = concat(var.tags, ["regular-storage", local.firewall_tag])

  resize_disk = false
}

# Cloud firewall: SSH and libp2p/KadDHT TCP. All egress allowed. Covers MP + RS.
resource "digitalocean_firewall" "mp" {
  name = "${var.name_prefix}-fw"
  tags = [local.firewall_tag]

  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "tcp"
    port_range       = "8080"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "icmp"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}

# Spaces bucket that hosts the published artifacts. The bucket itself stays
# private; individual objects are uploaded with a public-read ACL below.
# Credentials come from the provider (SPACES_* env vars). The Spaces key is
# created out-of-band by scripts/00-spaces-key.sh — Terraform never mints it.
resource "digitalocean_spaces_bucket" "artifacts" {
  name   = local.bucket
  region = var.region
  acl    = "private"
}

# Ansible inventory rendered from live droplet data. Node 1 is the bootstrap.
resource "local_file" "ansible_inventory" {
  filename = "${path.module}/../ansible/inventory.ini"
  content = templatefile("${path.module}/templates/inventory.tftpl", {
    nodes = [
      for idx, d in digitalocean_droplet.mp : {
        name      = d.name
        ip        = d.ipv4_address
        location  = lookup(local.locations, d.region, d.region)
        index     = idx + 1
        bootstrap = idx == 0
      }
    ]
    rs_nodes = [
      for idx, d in digitalocean_droplet.rs : {
        name     = d.name
        ip       = d.ipv4_address
        index    = idx + 1
        location = lookup(local.locations, d.region, d.region)
      }
    ]
  })
}

# ---------------------------------------------------------------------------
# Keep the existing [0] addresses even in a fresh checkout. Missing files
# must never turn into a plan to delete published objects. Provisioning
# targets the infrastructure first, before these files are generated.
resource "digitalocean_spaces_bucket_object" "tcp_sprs_txt" {
  count = 1

  region = var.region
  bucket = digitalocean_spaces_bucket.artifacts.name
  key    = local.tcp_spr_key
  source = local.artifacts.tcp_txt
  etag   = try(filemd5(local.artifacts.tcp_txt), null)

  lifecycle {
    precondition {
      condition     = fileexists(local.artifacts.tcp_txt)
      error_message = "Missing published artifact. Run scripts/prepare.sh before planning an existing deployment."
    }
  }
  acl          = "public-read"
  content_type = "text/plain"
}

resource "digitalocean_spaces_bucket_object" "tcp_sprs_json" {
  count = 1

  region = var.region
  bucket = digitalocean_spaces_bucket.artifacts.name
  key    = local.tcp_json_key
  source = local.artifacts.tcp_json
  etag   = try(filemd5(local.artifacts.tcp_json), null)

  lifecycle {
    precondition {
      condition     = fileexists(local.artifacts.tcp_json)
      error_message = "Missing published artifact. Run scripts/prepare.sh before planning an existing deployment."
    }
  }
  acl          = "public-read"
  content_type = "application/json"
}

# Publish only after every node and the transfer check pass. Root metadata is
# independent of the network namespace, so subsequent deploys can compare it.
resource "digitalocean_spaces_bucket_object" "metadata" {
  count  = 1
  region = var.region
  bucket = digitalocean_spaces_bucket.artifacts.name
  key    = "metadata.json"
  source = "${path.module}/${var.artifacts_dir}/metadata.json"
  etag   = try(filemd5("${path.module}/${var.artifacts_dir}/metadata.json"), null)

  lifecycle {
    precondition {
      condition     = fileexists("${path.module}/${var.artifacts_dir}/metadata.json")
      error_message = "Missing published artifact. Run scripts/prepare.sh before planning an existing deployment."
    }
  }
  acl          = "public-read"
  content_type = "application/json"
}

# MP1 serves the ACME HTTP challenge and the HTTPS dashboard.
resource "digitalocean_firewall" "dashboard" {
  name        = "${var.name_prefix}-dashboard-fw"
  droplet_ids = [digitalocean_droplet.mp[0].id]
  inbound_rule {
    protocol         = "tcp"
    port_range       = "80"
    source_addresses = ["0.0.0.0/0"]
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "443"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
}
