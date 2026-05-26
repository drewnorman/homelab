{ config, lib, pkgs, ... }:
{
  networking.firewall.allowedTCPPorts = [ 3890 17170 ];

  users.groups.lldap-secrets = {};

  sops.secrets.lldap-jwt-secret = {
    sopsFile = ../../secrets/lldap.yaml;
    owner    = "root";
    group    = "lldap-secrets";
    mode     = "0440";
  };
  sops.secrets.lldap-admin-password = {
    sopsFile = ../../secrets/lldap.yaml;
    owner    = "root";
    group    = "lldap-secrets";
    mode     = "0440";
  };
  # One sops secret per user password; add a key to lldap.yaml for each.
  sops.secrets."lldap-user-primary-password" = {
    sopsFile = ../../secrets/lldap.yaml;
    owner    = "root";
    group    = "lldap-secrets";
    mode     = "0440";
  };
  sops.secrets.tailscale-auth-key = {
    sopsFile = ../../secrets/lldap.yaml;
    owner    = "root";
  };

  services.tailscale.authKeyFile = config.sops.secrets.tailscale-auth-key.path;

  systemd.services.lldap.serviceConfig.SupplementaryGroups = [ "lldap-secrets" ];

  services.lldap = {
    enable = true;

    settings = {
      http_port    = 17170;
      ldap_port    = 3890;
      ldap_base_dn = "dc=lab,dc=example,dc=org";
      http_url     = "https://users.lab.example.org";
      # /run is a tmpfs — cleared on every container restart, which is
      # what makes users declarative: restart wipes the DB, the provisioner
      # recreates only the users declared in this file.
      data_dir     = "/run/lldap";
    };

    environment = {
      LLDAP_JWT_SECRET_FILE     = config.sops.secrets.lldap-jwt-secret.path;
      LLDAP_LDAP_USER_PASS_FILE = config.sops.secrets.lldap-admin-password.path;
    };

    provision = {
      enable            = true;
      adminPasswordFile = config.sops.secrets.lldap-admin-password.path;

      groups = [
        { name = "lldap_strict_readonly"; displayName = "LLDAP Read-Only"; }
        { name = "media";                 displayName = "Media Users"; }
      ];

      users = [
        {
          username     = "primary";
          email        = "primary@example.org";
          displayName  = "Primary User";
          groups       = [ "lldap_strict_readonly" "media" ];
          passwordFile = config.sops.secrets."lldap-user-primary-password".path;
        }
        # Add more users here and run:
        #   nixos-rebuild switch --flake .#lldap --target-host root@192.0.2.24
        # Add a sops.secrets."lldap-user-<name>-password" entry for each new user.
      ];
    };
  };
}
