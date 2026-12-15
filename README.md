# Logos Storage - Private Devnet

This repository contains a self-contained Logos Storage devnet for the Digital Ocean platform. It includes storage nodes and mix relays, as well as a portal and dashboard. It's been mostly generated with AI.

----

## Network

The v0.4 devnet configuration provisions twelve DigitalOcean droplets. Terraform creates the infrastructure and generates the Ansible inventory. Ansible installs the storage module, starts the nodes, and publishes their bootstrap records.

| Node | Location | Role |
| --- | --- | --- |
| logos-mp-1 | San Francisco (`sfo3`) | Bootstrap, service provider, and dashboard host |
| logos-mp-2 | New York (`nyc3`) | Service provider |
| logos-mp-3 | London (`lon1`) | Service provider |
| logos-mp-4 | Amsterdam (`ams3`) | Service provider |
| logos-mp-5 | Frankfurt (`fra1`) | Service provider |
| logos-mp-6 | Bangalore (`blr1`) | Service provider |
| logos-mp-7 | Singapore (`sgp1`) | Service provider |
| logos-mp-8 | Sydney (`syd1`) | Service provider |
| logos-rs-1 | Toronto (`tor1`) | Regular storage, source datasets, and name publisher |
| logos-rs-2 | Frankfurt (`fra1`) | Regular storage and transfer verification |
| logos-rs-3 | Sydney (`syd1`) | Regular storage |
| logos-rs-4 | San Francisco (`sfo2`) | Regular storage |

MP1 starts with an empty bootstrap list. The other droplets bootstrap from MP1’s signed peer record (SPR) over TCP port 8080. Joining clients receive the TCP records for all eight MP nodes. Nodes discover Mix relays, DHT proxies, AutoNAT servers, and circuit relays through the network.

## Join the devnet

Open **Join Devnet** on the dashboard and run the installer for your platform. The page lists the prerequisites and provides a link to inspect each script. [Join Devnet](https://137.184.186.5/join)

| Platform | Installer |
| --- | --- |
| Linux x86-64 | [install-linux-x86_64.sh](https://logos-storage-network.fra1.digitaloceanspaces.com/v0.4/install-linux-x86_64.sh) |
| macOS 14+ on Apple Silicon | [install-macos-arm64.sh](https://logos-storage-network.fra1.digitaloceanspaces.com/v0.4/install-macos-arm64.sh) |

Run the executable printed by the installer and use **Start** to launch your node. New local nodes listen on port 8090. To update an existing installation, stop the node, quit the TUI, rerun the installer, and start the node again. The installer refreshes the bootstrap records and TUI and replaces the storage module when its deployed version or checksum changes. Your node identity, stored files, and local settings carry over. The default install directory is `~/.local/share/logos-devnet`. You can override it with `LOGOS_DEVNET_HOME`.

For a standalone storage client, generate a config from the published TCP records. The JSON and TOML commands write to stdout. TOML output requires the Python package `tomli-w`.

```bash
scripts/gen_config.sh json ./logos-storage-data > config.json
```

Use `toml` in place of `json` for TOML, or set `ARTIFACT_URL` to another bucket and prefix. The public bootstrap records are available as [JSON](https://logos-storage-network.fra1.digitaloceanspaces.com/v0.4/tcp-sprs.json) or [one record per line](https://logos-storage-network.fra1.digitaloceanspaces.com/v0.4/tcp-sprs.txt).

## Dashboard

The public HTTPS dashboard on MP1 refreshes node health every 30 seconds. Each card shows the node’s location, connections, DHT peers, and discovered providers. Expand **Detailed status** for the storage module’s debug response. Snapshots older than 90 seconds are marked stale. [Network health](https://137.184.186.5/)

- **Start / Stop.** Use the button on any node card to start or stop its `logoscore.service`. The dashboard stays online when MP1’s storage service stops.
- **Files.** Select the book or the 200 MiB random file and download it directly or via Mix. The presence indicator checks for the dataset CID in that node’s manifests. The download page estimates speed separately for the node download and the copy to the dashboard. Both stages verify SHA-256. Cached data can satisfy either mode. A completed file is available for 15 minutes.
- **Delete.** Removes the selected dataset from that node’s storage. RS1 retains the source copies. The file API and the node both enforce this restriction.
- **Name Service.** Use **Copy CID** beside `Farewell to Westphalia` or `Random 200MB` on RS1. Paste the name CID into another node’s **Resolve** field to retrieve its current dataset CID. RS1 checks its published records against the file catalog every minute while storage is active. The dashboard reads current name CIDs from RS1 on each refresh. After a module change, copy the current name again if a saved CID stops resolving.

Node health is public. Choose **Operator sign in** to enable start/stop, file downloads, deletion and name lookups. Use the username `operator`. To read the password, run `sudo cat /root/logos-dashboard-operator-password` on MP1. Job progress and downloaded files also require operator credentials. The file service runs at most two jobs at once and one per node. Nginx rate-limits node controls, job submissions and name lookups, and limits the concurrent requests and bandwidth on job status and content routes. Peers downloading directly over the storage network bypass these dashboard limits.

## Storage REST API

Use HTTPS on MP1 with Basic Auth. The username is `storage`. Retrieve the separate REST password on MP1 with `sudo cat /root/logos-rest-password`. Curl prompts for it when you run this example.

```sh
curl --fail --user storage https://137.184.186.5/rest/logos-rs-1/api/storage/v1/data
```

Replace `logos-rs-1` with any inventory name from `logos-rs-1` through `logos-rs-4` or `logos-mp-1` through `logos-mp-8`. Use `debug/info` in place of `data` to check the selected node. These credentials grant full storage API access, including deletion on RS1. Keep them private.

Each module listens on `127.0.0.1:27643`. Nginx on MP1 uses local SSH forwards for the other nodes. Check a tunnel on MP1 with `systemctl status logos-rest@logos-rs-1`. After provisioning the nodes and dashboard, rerun `ansible-playbook dashboard-playbook.yml --tags storage_rest` from `ansible/` to refresh the tunnels and verify access.

## Deploy

Run the commands below from the repository root on the deployment machine. You need Bash, Terraform 1.10+, `flock`, `jq`, Python 3, curl 7.75+, OpenSSH, `doctl`, and a Conda environment containing Ansible. The scripts activate `logos-storage-do` by default. Set `CONDA_ENV` to use another environment.

### Shared state and operator setup

Terraform uses the private, versioned Space `logos-storage-terraform-state` in Frankfurt, key `devnet/terraform.tfstate`. This bucket is managed separately and survives devnet teardown.

1. Export your own `DO_TOKEN` or `DIGITALOCEAN_ACCESS_TOKEN`, plus `SPACES_ACCESS_KEY_ID` and `SPACES_SECRET_ACCESS_KEY` for the artifact bucket. The latter pair can also be loaded from the ignored `scripts/.spaces.env` (mode 0600). If using a separate key for the state bucket, export `STATE_ACCESS_KEY_ID` and `STATE_SECRET_ACCESS_KEY`. Otherwise the Spaces key must cover both buckets. The backend needs list, read and write access plus deletion of lock objects. Treat state access as privileged.
2. Authorize your public key on the existing nodes and set `ANSIBLE_PRIVATE_KEY_FILE` to the absolute path of your private key, for example `export ANSIBLE_PRIVATE_KEY_FILE="$HOME/.ssh/devnet"`. Ansible reads this variable directly. Keep the provisioned DigitalOcean key name in Terraform unchanged.
3. For an existing devnet, run the following from the repository root on a new controller and before manual plans if another operator has deployed. This refreshes generated inventory, release and bootstrap files. It does not apply changes. The subshell scopes the AWS variables that Terraform uses for Spaces.

```bash
scripts/prepare.sh
(source scripts/env.sh && terraform -chdir=terraform plan)
```

Expect no changes for an unchanged deployment. Stop if a plan proposes recreating the fleet. Terraform uses a native state lock. The deploy, restart and destroy scripts also share `devnet/deployment.lock` across the entire operation. If a process dies, inspect that object's operation, UTC timestamp and ID, confirm the owner has stopped, then remove only the stale deployment lock. Coordinate direct Ansible and Terraform commands separately.

### Deploy the network

The per-node region assignments are in `terraform/main.tf`. The checked-in `terraform/terraform.tfvars` selects Ubuntu 24.04, droplet size `s-4vcpu-8gb`, the Frankfurt Spaces bucket, and the `v0.4` object prefix. Changing a live droplet’s region requires replacing it.

```bash
scripts/deploy.sh
```

The script selects the newest published storage module from the dev catalog, requires a Linux AMD64 build, and saves the version, download URL, and SHA-256 in `artifacts/release.json`. It compares that release with the bucket’s root `metadata.json` before changing infrastructure. Use `scripts/deploy.sh --force` when you intend to redeploy the same version.

Ansible installs checksum-verified precompiled packages with the pinned `logosctl` 0.3.2, starts the `logoscore` systemd service, and preloads the book and a random file on each RS node. The dashboard takes its catalog from RS1. The deployment publishes the TCP bootstrap records, verifies the network and dashboard, then records the successful module version in [deployment metadata](https://logos-storage-network.fra1.digitaloceanspaces.com/metadata.json).

## Verify and operate

```bash
(source scripts/env.sh && terraform -chdir=terraform output -raw dashboard_url)
python3 -m unittest discover -s tests -v
source scripts/conda.sh
(cd ansible && ansible-playbook verify-playbook.yml -e @../artifacts/release.json)
```

The live verification checks the nodes’ module versions, DHT routing and all four provider tables. It also resolves both dashboard names on MP1 and compares them with the catalog. To run just the name check, use `ansible-playbook verify-playbook.yml --tags dashboard_names` from `ansible/`. It compares the published bootstrap records with the controller’s exports, then uploads a fresh 1 MiB file to RS1, downloads it privately on RS2, and compares checksums.

- **Logs.** The storage daemon writes to `/var/log/logoscore.log` on each droplet. For a recent excerpt across the fleet, run `(cd ansible && ansible all -m command -a 'tail -n 20 /var/log/logoscore.log')` with the Ansible environment active. On MP1, use `journalctl -u logos-dashboard -u logos-dashboard-files` for the collector and file API.
- **Restart nodes.** Run `scripts/restart.sh` with the generated inventory present. It restarts MP1 first, then the MP followers one at a time, then the RS nodes. A full deployment also refreshes the public bootstrap records.
- **Update the dashboard.** From `ansible/`, run `ansible-playbook dashboard-playbook.yml -e @../artifacts/release.json`. To update just the portal pages and nginx routes, use `ansible-playbook dashboard-playbook.yml --tags portal --limit mp_bootstrap`. MP1 serves a browser-trusted Let’s Encrypt certificate for its current public IPv4. Port 80 serves the ACME challenge. Certbot renews automatically and reloads nginx. To reapply just TLS after the dashboard firewall is provisioned, use `ansible-playbook dashboard-playbook.yml --tags dashboard_tls --limit mp_bootstrap`.
- **Publish installers.** If RS1’s catalog changes, refresh `local-test/catalog.json` before building the native installers. Extract `install.sh` from each platform’s GitHub Actions bundle and run `scripts/publish-join-installer.sh /path/to/extracted/install.sh` for each. The publisher selects the public filename from the embedded platform and verifies the uploaded script.
- **Teardown.** `scripts/destroy.sh` runs Terraform destroy with automatic approval. The separately published installers must be removed before Spaces can delete a nonempty bucket. Use `--delete-key` only for a disposable artifact key. It revokes the configured Spaces key and removes the local credentials file. Keep state access available independently.
