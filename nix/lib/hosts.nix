# Central host registry. IPs must match terraform/variables.tf service_ips defaults.
{
  core = {
    hostname         = "lab-core";
    ip               = "192.0.2.25";
    networkInterface = "ens18";
    bootDevice       = "/dev/vda";
    rootDevice       = "/dev/disk/by-label/nixos";
    rootFsType       = "ext4";
  };
  adguard = {
    hostname = "lab-adguard";
    ip       = "192.0.2.20";
  };
  edge = {
    hostname = "lab-edge";
    ip       = "192.0.2.21";
  };
  monitoring = {
    hostname = "lab-monitoring";
    ip       = "192.0.2.22";
  };
  authelia = {
    hostname = "lab-authelia";
    ip       = "192.0.2.23";
  };
  lldap = {
    hostname = "lab-lldap";
    ip       = "192.0.2.24";
  };
  jellyfin = {
    hostname = "lab-jellyfin";
    ip       = "192.0.2.26";
  };
  arr = {
    hostname = "lab-arr";
    ip       = "192.0.2.27";
  };
  qbittorrent = {
    hostname = "lab-qbittorrent";
    ip       = "192.0.2.28";
  };
}
