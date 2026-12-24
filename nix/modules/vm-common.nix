# Shared base configuration for the consolidated NixOS VM.
{
  lib,
  pkgs,
  deployment,
  hostMeta,
  modulesPath,
  ...
}:
{
  imports = [
    "${modulesPath}/profiles/qemu-guest.nix"
  ];

  networking.hostName = hostMeta.hostname;

  boot.loader.grub = {
    enable = lib.mkDefault true;
    device = lib.mkDefault (hostMeta.bootDevice or "/dev/sda");
  };

  fileSystems."/" = {
    device = lib.mkDefault (hostMeta.rootDevice or "/dev/disk/by-label/nixos");
    fsType = lib.mkDefault (hostMeta.rootFsType or "ext4");
  };

  services.qemuGuest.enable = true;

  networking.useDHCP = false;
  networking.interfaces.${hostMeta.networkInterface or "ens18"}.ipv4.addresses = [
    {
      address = hostMeta.ip;
      prefixLength = 24;
    }
  ];
  networking.defaultGateway = hostMeta.gateway;
  networking.nameservers = [ hostMeta.gateway ];

  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = true;
      substituters = [ "https://cache.nixos.org" ];
      trusted-public-keys = [ "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=" ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
  };

  time.timeZone = "America/Denver";
  i18n.defaultLocale = "en_US.UTF-8";

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
    hostKeys = [
      {
        type = "ed25519";
        path = "/etc/ssh/ssh_host_ed25519_key";
      }
      {
        type = "rsa";
        bits = 4096;
        path = "/etc/ssh/ssh_host_rsa_key";
      }
    ];
  };

  users.users = {
    root.openssh.authorizedKeys.keys = deployment.sshAuthorizedKeys;
    ${deployment.operator} = {
      isNormalUser = true;
      extraGroups = [ "wheel" ];
      openssh.authorizedKeys.keys = deployment.sshAuthorizedKeys;
    };
  };
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [
      22
      80
      443
    ];
    allowedUDPPorts = [ 53 ];
    checkReversePath = "loose";
  };

  services.prometheus.exporters.node = {
    enable = true;
    enabledCollectors = [ "systemd" ];
    openFirewall = false;
  };

  environment.systemPackages = with pkgs; [
    curl
    htop
    iproute2
    vim
  ];

  system.autoUpgrade.enable = false;
  assertions = [
    {
      assertion = builtins.getEnv "HOMELAB_NETWORK_CONFIG" == "" || deployment.sshAuthorizedKeys != [ ];
      message = "Private deployments require at least one SSH authorized key.";
    }
    {
      assertion =
        builtins.match "/dev/disk/by-uuid/[0-9a-fA-F-]+" deployment.externalStorageDevice != null;
      message = "Use a stable filesystem UUID for the media disk.";
    }
  ];

  system.stateVersion = "25.05";
}
