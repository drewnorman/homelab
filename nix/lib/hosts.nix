# Central host registry.
{
  core = {
    hostname         = "lab-core";
    ip               = "192.0.2.20";
    sshHost          = "lab-core";
    tailscaleSshHost = "lab-core-ts";
    networkInterface = "ens18";
    bootDevice       = "/dev/vda";
    rootDevice       = "/dev/disk/by-label/nixos";
    rootFsType       = "ext4";
  };
}
