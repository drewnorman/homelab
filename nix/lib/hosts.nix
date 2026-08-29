# Central host registry.
{
  core = {
    hostname         = "lab-core";
    ip               = "192.0.2.20";
    sshHost          = "192.0.2.20";
    tailscaleSshHost = "lab-core-ts";
    networkInterface = "ens18";
    bootDevice       = "/dev/vda";
    rootDevice       = "/dev/disk/by-label/nixos";
    rootFsType       = "ext4";
  };
}
