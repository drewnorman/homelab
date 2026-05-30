# Central host registry. IPs must match the OpenTofu lab-core VM settings.
{
  core = {
    hostname         = "lab-core";
    ip               = "192.0.2.20";
    tailscaleIp      = "192.0.2.50";
    networkInterface = "ens18";
    bootDevice       = "/dev/vda";
    rootDevice       = "/dev/disk/by-label/nixos";
    rootFsType       = "ext4";
  };
}
