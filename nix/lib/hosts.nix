# Central host registry.
network: {
  core = {
    hostname = "lab-core";
    inherit (network)
      ip
      gateway
      trustedCidr
      tailscaleSshHost
      tailscaleRoutes
      adguardDhcpRange
      frigate
      catTv
      ;
    networkMonitoring = network.networkMonitoring or { };
    sshHost = network.ip;
    networkInterface = "ens18";
    bootDevice = "/dev/vda";
    rootDevice = "/dev/disk/by-label/nixos";
    rootFsType = "ext4";
  };
}
