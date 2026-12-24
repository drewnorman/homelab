#!/usr/bin/env bash
set -euo pipefail

: "${LAB_CORE_HOST:?Set LAB_CORE_HOST to the guest SSH address}"
# Resolve relative overrides from nix/ just like the deployment apps.
cd nix
network=${HOMELAB_NETWORK_CONFIG:-../.secrets/household-network.json}
if [[ ! -f $network || ! -r $network ]]; then
  echo "Set HOMELAB_NETWORK_CONFIG to a readable private network file." >&2
  exit 1
fi
network=$(realpath -- "$network")
device=$(jq -er '.externalStorageDevice' "$(dirname -- "$network")/deployment.json")
[[ $device =~ ^/dev/disk/by-uuid/[0-9a-fA-F-]+$ ]] || {
  echo "Expected a filesystem UUID in deployment.json." >&2
  exit 1
}

# Only the Prometheus JSON goes to stdout for local parsing. The guest needs no jq.
ssh -T -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=yes \
  "root@$LAB_CORE_HOST" bash -s -- "$device" <<'REMOTE' |
set -euo pipefail
exec 3>&1 >&2
status=0
warn() { echo "WARNING: $*"; status=1; }

printf 'Active system: '
readlink -f /run/current-system || warn "Cannot resolve active system"
printf 'System profile: '
readlink /nix/var/nix/profiles/system || warn "Cannot resolve system profile"
if ! failed=$(systemctl --failed --no-legend --no-pager --plain); then
  warn "Cannot inspect systemd units"
elif [[ -n $failed ]]; then
  warn "Failed units"
  echo "$failed"
else
  echo "No failed units"
fi

# Inspect the mount table first. Accessing an absent automount can start it.
disk=$(lsblk -dnro MAJ:MIN "$1") || disk=
mounts=$(findmnt --kernel -rn -o MAJ:MIN,FSROOT,TARGET,VFS-OPTIONS,FS-OPTIONS,FSTYPE) || mounts=
paths=(/)
for path in /srv/storage/external /srv/media /srv/downloads; do
  root=${path#/srv}
  if [[ $path == /srv/storage/external ]]; then root=/; fi
  if [[ -n $disk ]] && awk -v disk="$disk" -v root="$root" -v path="$path" '
    $3 == path { ok = ($1 == disk && $2 == root && $4 ~ /^rw(,|$)/ && $5 ~ /^rw(,|$)/ && $6 == "ext4") }
    END { exit !ok }
  ' <<<"$mounts"; then
    echo "$path matches the expected SSD and directory"
    if [[ $root == / ]]; then paths+=("$path"); fi
  else
    warn "$path is missing, read-only or on the wrong storage"
  fi
done
df -h "${paths[@]}" || warn "Cannot read disk usage"
df -i "${paths[@]}" || warn "Cannot read inode usage"
free -h || warn "Cannot read memory usage"
cat /proc/pressure/memory || warn "Cannot read memory pressure"
if ! unhealthy=$(podman ps --filter health=unhealthy --format '{{.Names}}'); then
  warn "Cannot inspect Podman containers"
elif [[ -n $unhealthy ]]; then
  warn "Unhealthy containers: $unhealthy"
else
  echo "No unhealthy containers"
fi

probe() {
  if curl -fsS --max-time 5 -o /dev/null "http://127.0.0.1:$2"; then
    echo "OK $1"
  else
    warn "$1 health check failed ($2)"
  fi
}
probe Prometheus 9090/-/ready
probe Alertmanager 9093/-/ready
probe Grafana 13000/health
probe Jellyfin 8096/health
curl -fsS --max-time 5 http://127.0.0.1:9090/api/v1/alerts >&3 || warn "Cannot query alerts"
exit "$status"
REMOTE
  jq -er '
    if .status != "success" then error("Alert query failed") else
      [.data.alerts[] | select(.state == "firing") | .labels.alertname] |
      if length == 0 then "No firing alerts" else error("Firing alerts: " + join(", ")) end
    end'
