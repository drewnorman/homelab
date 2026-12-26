{
  config,
  lib,
  deployment,
  coreSettings,
  ...
}:

let
  inherit (coreSettings)
    domain
    baseDn
    customAutheliaLogin
    local
    ;
in
{
  assertions = [
    {
      assertion = deployment.users.primary.username != deployment.users.secondary.username;
      message = "Use distinct usernames for the two household password slots.";
    }
    {
      assertion = lib.any (
        user: lib.elem "ai_admins" user.groups && lib.elem "ai_users" user.groups
      ) config.services.lldap.provision.users;
      message = "Open WebUI needs at least one administrator with AI access.";
    }
  ];

  users.groups.lldap-secrets = { };

  sops.secrets.lldap-jwt-secret = {
    sopsFile = ../../secrets/lldap.yaml;
    owner = "root";
    group = "lldap-secrets";
    mode = "0440";
  };
  sops.secrets.lldap-admin-password = {
    sopsFile = ../../secrets/lldap.yaml;
    owner = "root";
    group = "lldap-secrets";
    mode = "0440";
  };
  sops.secrets."lldap-user-primary-password" = {
    sopsFile = ../../secrets/lldap.yaml;
    owner = "root";
    group = "lldap-secrets";
    mode = "0440";
  };
  sops.secrets."lldap-user-secondary-password" = {
    sopsFile = ../../secrets/lldap.yaml;
    owner = "root";
    group = "lldap-secrets";
    mode = "0440";
  };

  sops.secrets.authelia-jwt-secret = {
    sopsFile = ../../secrets/authelia.yaml;
    owner = "authelia-main";
  };
  sops.secrets.authelia-session-secret = {
    sopsFile = ../../secrets/authelia.yaml;
    owner = "authelia-main";
  };
  sops.secrets.authelia-storage-encryption-key = {
    sopsFile = ../../secrets/authelia.yaml;
    owner = "authelia-main";
  };
  sops.secrets.authelia-lldap-password = {
    sopsFile = ../../secrets/authelia.yaml;
    owner = "authelia-main";
  };

  systemd.services.lldap.serviceConfig.SupplementaryGroups = [ "lldap-secrets" ];
  services.lldap = {
    enable = true;
    settings = {
      http_port = 17170;
      ldap_port = 3890;
      ldap_base_dn = baseDn;
      http_url = "https://users.${domain}";
      data_dir = "/var/lib/lldap";
      force_ldap_user_pass_reset = "always";
    };
    environment = {
      LLDAP_JWT_SECRET_FILE = config.sops.secrets.lldap-jwt-secret.path;
      LLDAP_LDAP_USER_PASS_FILE = config.sops.secrets.lldap-admin-password.path;
    };
    provision = {
      enable = true;
      adminPasswordFile = config.sops.secrets.lldap-admin-password.path;
      groups = [
        {
          name = "lldap_strict_readonly";
          displayName = "LLDAP Read-Only";
        }
        {
          name = "homelab_admins";
          displayName = "Homelab Admins";
        }
        {
          name = "media";
          displayName = "Media Users";
        }
        {
          name = "ai_users";
          requiredForStartup = false;
          displayName = "Homelab AI Users";
        }
        {
          name = "ai_admins";
          requiredForStartup = false;
          exactMembership = true;
          displayName = "Homelab AI Administrators";
        }
      ];
      users =
        map
          (
            slot:
            deployment.users.${slot}
            // {
              passwordFile = config.sops.secrets."lldap-user-${slot}-password".path;
            }
          )
          [
            "primary"
            "secondary"
          ];
    };
  };

  services.authelia.instances.main = {
    enable = true;
    secrets = {
      jwtSecretFile = config.sops.secrets.authelia-jwt-secret.path;
      sessionSecretFile = config.sops.secrets.authelia-session-secret.path;
      storageEncryptionKeyFile = config.sops.secrets.authelia-storage-encryption-key.path;
    };
    settings = {
      theme = "auto";
      server = {
        address = "tcp://127.0.0.1:9091";
      }
      // lib.optionalAttrs customAutheliaLogin {
        asset_path = ../../assets/authelia;
      };
      log = {
        level = "info";
        keep_stdout = true;
      };
      totp = {
        issuer = domain;
        period = 30;
        skew = 1;
      };
      authentication_backend.ldap = {
        implementation = "lldap";
        address = "ldap://${local.lldapLdap}";
        base_dn = baseDn;
        user = "uid=admin,ou=people,${baseDn}";
      };
      access_control = {
        default_policy = "deny";
        rules = [
          {
            domain = domain;
            policy = "one_factor";
            subject = [
              "group:homelab_admins"
              "group:media"
            ];
          }
          {
            domain = "ai.${domain}";
            policy = "one_factor";
            subject = [ "group:ai_users" ];
          }
          {
            domain = [
              "users.${domain}"
              "adguard.${domain}"
              "dns.${domain}"
              "grafana.${domain}"
              "logs.${domain}"
              "status.${domain}"
              "prometheus.${domain}"
              "metrics.${domain}"
              "alerts.${domain}"
              "house.${domain}"
              "assistant.${domain}"
              "cams.${domain}"
              "prowlarr.${domain}"
              "indexers.${domain}"
            ];
            policy = "one_factor";
            subject = [ "group:homelab_admins" ];
          }
          {
            domain = [
              "radarr.${domain}"
              "movies.${domain}"
              "sonarr.${domain}"
              "tv.${domain}"
              "bazarr.${domain}"
              "subtitles.${domain}"
              "qbittorrent.${domain}"
              "torrents.${domain}"
            ];
            policy = "one_factor";
            subject = [ "group:media" ];
          }
        ];
      };
      session.cookies = [
        {
          name = "authelia_session";
          domain = domain;
          authelia_url = "https://auth.${domain}";
          default_redirection_url = "https://${domain}";
          expiration = "12h";
          inactivity = "1h";
          remember_me = "1M";
        }
      ];
      regulation = {
        max_retries = 5;
        find_time = "5m";
        ban_time = "15m";
      };
      storage.local.path = "/var/lib/authelia-main/db.sqlite3";
      notifier.filesystem.filename = "/var/lib/authelia-main/notification.txt";
    };
  };

  systemd.services."authelia-main".environment = {
    AUTHELIA_AUTHENTICATION_BACKEND_LDAP_PASSWORD_FILE =
      config.sops.secrets.authelia-lldap-password.path;
  };
}
