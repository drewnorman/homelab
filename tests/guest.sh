#!/usr/bin/env bash
set -euo pipefail

source tests/fixture.sh
mkdir "$tmp"/{nix,scripts,bin,private}
cp justfile "$tmp"
cp scripts/doctor.sh "$tmp/scripts"
cp nix/lib/deployment.example.json "$tmp/private/deployment.json"
cd "$tmp"
touch private/network.json
ln -s ../private/network.json nix/override.json
export PATH="$tmp/bin:$PATH" LAB_CORE_HOST=example.org HOMELAB_NETWORK_CONFIG=override.json

cat > bin/nix <<'STUB'
#!/usr/bin/env bash
[[ $PWD == */nix ]] || exit 1
echo "$*" >> ../calls
STUB
cat > bin/ssh <<'STUB'
#!/usr/bin/env bash
[[ $* == *'root@example.org bash -s -- /dev/disk/by-uuid/'* ]] || exit 1
set -- "${!#}"
readlink() { echo fixture; }
systemctl() { :; }
free() { :; }
cat() { :; }
podman() { [[ $scenario != outage ]]; }
lsblk() { [[ $scenario != missing ]] && echo '8:1'; }
findmnt() {
  echo '0:1 / /srv/storage/external rw rw autofs'
  if [[ $scenario == automount ]]; then return; fi
  echo "8:1 / /srv/storage/external rw ${FS_MODE:-rw} ext4"
  echo "8:1 /${MEDIA_ROOT:-media} /srv/media rw rw ext4"
  echo '8:1 /downloads /srv/downloads rw rw ext4'
}
df() {
  if [[ $scenario == automount && $* == */srv/* ]]; then echo 'unexpected mount access'; fi
}
curl() {
  if [[ $* == */alerts ]]; then
    printf '{"status":"success","data":{"alerts":[{"state":"%s","labels":{"alertname":"Fixture"}}]}}' "${STATE:-pending}"
  elif [[ $scenario == outage && $* == *13000/health ]]; then return 1; fi
}
source /dev/stdin
STUB
chmod +x bin/*
just deploy deploy-tailscale
diff -u <(printf '%s\n' 'run .#deploy-core' 'run .#deploy-core-tailscale') calls

expect_warning() {
  if scenario=$1 just doctor >report 2>&1; then exit 1; fi
  grep -q "$2" report
}
scenario=healthy just doctor >report 2>&1
grep -q 'No firing alerts' report
expect_warning missing 'WARNING: /srv/storage/external'
expect_warning automount 'WARNING: /srv/storage/external'
if grep -q 'unexpected mount access' report; then exit 1; fi
MEDIA_ROOT=wrong expect_warning wrong 'WARNING: /srv/media'
FS_MODE=ro expect_warning readonly 'WARNING: /srv/storage/external'
STATE=firing expect_warning alerts 'Firing alerts: Fixture'
expect_warning outage 'Cannot inspect Podman'
grep -q 'Grafana health check failed' report
grep -q 'OK Jellyfin' report
grep -q 'No firing alerts' report
echo 'Guest deployment routing and health tests passed.'
