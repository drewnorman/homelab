{ config, lib, pkgs, hostMeta, ... }:

let
  inherit (import ./settings.nix)
    domain
    baseDn
    enableTls
    externalScheme
    customAutheliaLogin
    syslogPort
    netflowPort
    grafanaSocket
    grafanaHealthPort
    local
    frigateContainerIp
    ;

  dashyConfig = import ./dashy-config.nix { inherit pkgs; };

  autheliaGuard = ''
    auth_request /authelia;
    auth_request_set $auth_user   $upstream_http_remote_user;
    auth_request_set $auth_groups $upstream_http_remote_groups;
    auth_request_set $auth_name   $upstream_http_remote_name;
    auth_request_set $auth_email  $upstream_http_remote_email;
    proxy_set_header Remote-User      $auth_user;
    proxy_set_header Remote-Groups    $auth_groups;
    proxy_set_header Remote-Name      $auth_name;
    proxy_set_header Remote-Email     $auth_email;
    proxy_set_header X-Forwarded-User $auth_user;
  '';

  autheliaLocations = {
    "/authelia" = {
      proxyPass = "http://${local.authelia}/api/authz/auth-request";
      extraConfig = ''
        internal;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_set_header X-Original-Method $request_method;
        proxy_set_header X-Original-URL $scheme://$http_host$request_uri;
        proxy_set_header X-Forwarded-Method $request_method;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-Host $http_host;
        proxy_set_header X-Forwarded-URI $request_uri;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header Authorization "";
      '';
    };
    "@authelia_login" = {
      return = "302 ${externalScheme}://auth.${domain}/?rd=$scheme://$http_host$request_uri";
    };
  };

  mkVhost = { backend, sso ? false, aliases ? [] }: {
    serverAliases = aliases;
    extraConfig   = lib.optionalString sso "error_page 401 = @authelia_login;";
    locations     = lib.optionalAttrs sso autheliaLocations // {
      "/" = {
        proxyPass       = "http://${backend}";
        proxyWebsockets = true;
        extraConfig     = lib.optionalString sso autheliaGuard;
      };
    };
  } // lib.optionalAttrs enableTls {
    useACMEHost = domain;
    forceSSL = true;
  };

  mkAutheliaVhost =
    let
      backgroundPath = "/homelab-authelia-background.jpg";
      cssPath = "/homelab-authelia.css";
      base = mkVhost { backend = local.authelia; };
    in
      if !customAutheliaLogin then base else base // {
        locations = base.locations // {
          "= ${backgroundPath}" = {
            extraConfig = ''
              alias ${../../assets/authelia/background.jpg};
              default_type image/jpeg;
              add_header Cache-Control "public, max-age=300";
            '';
          };
          "= ${cssPath}" = {
            extraConfig = ''
              alias ${../../assets/authelia/homelab.css};
              default_type text/css;
              add_header Cache-Control "public, max-age=300";
            '';
          };
          "/" = base.locations."/" // {
            extraConfig = ''
              proxy_set_header Accept-Encoding "";
              sub_filter_once on;
              sub_filter_types text/html;
              sub_filter '</head>' '<link rel="stylesheet" href="${cssPath}"></head>';
            '';
          };
        };
      };

  mkJellyfinVhost = { backend, aliases ? [] }:
    let
      base = mkVhost { inherit backend aliases; };
    in
      base // {
        locations = base.locations // {
          "/" = base.locations."/" // {
            extraConfig = ''
              proxy_set_header Accept-Encoding "";
              sub_filter_once on;
              sub_filter_types text/html;
              sub_filter '</head>' '<script src="/JellyfinEnhanced/script"></script></head>';
            '';
          };
        };
      };

  mkHomeAssistantVhost = { backend }:
    let
      base = mkVhost { inherit backend; };
    in
      base // {
        locations = base.locations // {
          "/" = base.locations."/" // {
            extraConfig = ''
              allow 127.0.0.1;
              allow ::1;
              allow ${hostMeta.trustedCidr};
              allow 203.0.113.0/24; # Example tailnet range
              allow fd7a:115c:a1e0::/48;
              deny all;
            '';
          };
        };
      };
in
{
  imports = [
    ../../modules/service-memory.nix

    # Infrastructure
    ./storage.nix

    # Portal and observability
    ./dashy.nix
    ./monitoring.nix
    ./logging.nix

    # Home automation and AI
    ./home-assistant.nix
    ./mqtt.nix
    ./frigate.nix
    ./voice.nix
    ./ai.nix

    # Media
    ./jellyfin.nix
    ./media.nix
    ./media-integrations.nix
    ./bazarr.nix
    ./qbittorrent.nix
  ];

  # Use the gateway resolver for local and public names.
  networking.nameservers = lib.mkForce [ hostMeta.gateway ];
  # Keep MQTT on the LAN for cameras and Home Assistant; tailnet clients use
  # the authenticated HTTPS routes and split DNS instead.
  networking.firewall.allowedTCPPorts = [ 53 ];
  networking.firewall.interfaces.${hostMeta.networkInterface}.allowedTCPPorts = [ 1883 ];
  networking.firewall.allowedUDPPorts = [ 53 ];
  networking.firewall.extraCommands = ''
    iptables -w -A nixos-fw -i podman0 \
      -s ${lib.escapeShellArg frigateContainerIp} -d ${lib.escapeShellArg hostMeta.ip} \
      -p tcp --dport 1883 -j nixos-fw-accept
    iptables -w -A nixos-fw -i ${lib.escapeShellArg hostMeta.networkInterface} \
      -s ${lib.escapeShellArg config.networking.defaultGateway.address} -d ${lib.escapeShellArg hostMeta.ip} \
      -p tcp --dport ${toString syslogPort} -j nixos-fw-accept
    iptables -w -A nixos-fw -i ${lib.escapeShellArg hostMeta.networkInterface} \
      -s ${lib.escapeShellArg config.networking.defaultGateway.address} -d ${lib.escapeShellArg hostMeta.ip} \
      -p udp --dport ${toString netflowPort} -j nixos-fw-accept
  '';

  environment.systemPackages = with pkgs; [
    alsa-utils
    nfdump
    usbutils
  ];

  users.groups.lldap-secrets = {};

  systemd.tmpfiles.rules = [
    "d /srv/homelab 0755 root root -"
    "d /srv/media 2775 root media -"
    "d /srv/media/movies 2775 root media -"
    "d /srv/media/tv 2775 root media -"
    "d /srv/storage 0755 root root -"
    "d /srv/storage/external 0755 root root -"
    "d /srv/downloads 2775 root media -"
    "d /srv/downloads/complete 2775 root media -"
    "d /srv/downloads/incomplete 2775 root media -"
    "d /var/lib/flaresolverr 0750 root root -"
    "d /var/lib/open-webui 0700 root root -"
    "d /var/lib/wyoming 0755 root root -"
    "d /var/lib/wyoming/openwakeword 0755 root root -"
    "d /var/lib/wyoming/openwakeword/custom 0755 root root -"
    "d /var/log/authelia 0750 authelia-main authelia-main -"
  ];

  sops.secrets.cloudflare-dns-api-token = lib.mkIf enableTls {
    sopsFile = ../../secrets/edge.yaml;
    owner = "acme";
    group = "acme";
    restartUnits = [ "acme-${domain}.service" ];
  };
  sops.secrets.tailscale-auth-key = {
    sopsFile = ../../secrets/edge.yaml;
    owner = "root";
  };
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

  services.tailscale = {
    enable = true;
    authKeyFile = config.sops.secrets.tailscale-auth-key.path;
    useRoutingFeatures = "server";
    extraUpFlags = [ "--accept-dns=false" ]
      ++ lib.optional (hostMeta.tailscaleRoutes != [])
        "--advertise-routes=${lib.concatStringsSep "," hostMeta.tailscaleRoutes}";
  };

  security.acme = lib.mkIf enableTls {
    acceptTerms = true;
    defaults.email = "primary@example.org";
    certs.${domain} = {
      domain = "*.${domain}";
      extraDomainNames = [ domain ];
      dnsProvider = "cloudflare";
      environmentFile = config.sops.secrets.cloudflare-dns-api-token.path;
      group = "nginx";
    };
  };
  systemd.services."acme-${domain}".serviceConfig.TimeoutStartSec = lib.mkIf enableTls "10min";

  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";

  systemd.services.nginx.serviceConfig.SupplementaryGroups = [ "grafana-proxy" ];

  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    recommendedOptimisation = true;
    recommendedGzipSettings = true;

    virtualHosts = {
      "auth.${domain}" = mkAutheliaVhost // { serverAliases = [ "sso.${domain}" ]; };
      "users.${domain}" = mkVhost { backend = local.lldapHttp; };
      "adguard.${domain}" = mkVhost { backend = local.adguard; sso = true; aliases = [ "dns.${domain}" ]; };
      "${domain}" = (mkVhost { backend = local.dashy; sso = true; }) // {
        locations = (mkVhost { backend = local.dashy; sso = true; }).locations // {
          "= /conf.yml" = {
            extraConfig = ''
              alias ${dashyConfig};
              default_type text/yaml;
              add_header Cache-Control "no-store";
            '';
          };
          "= /homelab-background.jpg" = {
            extraConfig = ''
              alias ${../../assets/authelia/background.jpg};
              default_type image/jpeg;
              add_header Cache-Control "public, max-age=300";
            '';
          };
          "= /homelab-logo.png" = {
            extraConfig = ''
              alias ${../../assets/authelia/logo.png};
              default_type image/png;
              add_header Cache-Control "public, max-age=300";
            '';
          };
        };
      };
      "grafana.${domain}" = mkVhost {
        backend = "unix:${grafanaSocket}";
        sso = true;
        aliases = [ "status.${domain}" "logs.${domain}" ];
      };
      "grafana-health" = {
        listen = [{ addr = "127.0.0.1"; port = grafanaHealthPort; }];
        locations."= /health" = {
          proxyPass = "http://unix:${grafanaSocket}:/api/health";
          recommendedProxySettings = false;
          extraConfig = ''
            if ($request_method !~ ^(GET|HEAD)$) {
              add_header Allow "GET, HEAD" always;
              return 405;
            }
            proxy_pass_request_headers off;
            proxy_pass_request_body off;
            proxy_set_header Content-Length "";
          '';
        };
        locations."/".return = "404";
      };
      "prometheus.${domain}" = mkVhost { backend = local.prometheus; sso = true; aliases = [ "metrics.${domain}" ]; };
      "alerts.${domain}" = mkVhost { backend = local.alertmanager; sso = true; };
      "house.${domain}" = mkHomeAssistantVhost { backend = local.homeassistant; };
      "assistant.${domain}" = {
        locations."/".return = "308 ${externalScheme}://house.${domain}$request_uri";
      } // lib.optionalAttrs enableTls {
        useACMEHost = domain;
        forceSSL = true;
      };
      "cams.${domain}" = mkVhost { backend = local.frigate; sso = true; };
      "jellyfin.${domain}" = mkJellyfinVhost { backend = local.jellyfin; aliases = [ "watch.${domain}" ]; };
      "jellyseerr.${domain}" = mkVhost { backend = local.jellyseerr; aliases = [ "catalog.${domain}" ]; };
      "radarr.${domain}" = mkVhost { backend = local.radarr; sso = true; aliases = [ "movies.${domain}" ]; };
      "sonarr.${domain}" = mkVhost { backend = local.sonarr; sso = true; aliases = [ "tv.${domain}" ]; };
      "prowlarr.${domain}" = mkVhost { backend = local.prowlarr; sso = true; aliases = [ "indexers.${domain}" ]; };
      "bazarr.${domain}" = mkVhost { backend = local.bazarr; sso = true; aliases = [ "subtitles.${domain}" ]; };
      "qbittorrent.${domain}" = mkVhost { backend = local.qbittorrent; sso = true; aliases = [ "torrents.${domain}" ]; };
      "ai.${domain}" =
        let
          base = mkVhost { backend = local.ai; sso = true; };
        in
          base // {
            locations = base.locations // {
              "/" = base.locations."/" // {
                extraConfig = autheliaGuard + ''
                  set $open_webui_role user;
                  if ($auth_email = primary@example.org) {
                    set $open_webui_role admin;
                  }
                  proxy_set_header X-OpenWebUI-Role $open_webui_role;
                '';
              };
            };
          };
    };
  };

  services.adguardhome = {
    enable = true;
    openFirewall = false;
    host = "127.0.0.1";
    port = 3001;
    mutableSettings = false;
    settings = {
      users = [];
      dns = {
        bind_hosts = [ "0.0.0.0" ];
        port = 53;
        upstream_dns = [ "https://dns.cloudflare.com/dns-query" ];
        bootstrap_dns = [
          "9.9.9.10"
          "149.112.112.10"
          "2620:fe::10"
          "2620:fe::fe:10"
        ];
        fallback_dns = [ "https://dns.google/dns-query" ];
        blocked_hosts = [ "version.bind" "id.server" "hostname.bind" ];
      };
      dhcp = {
        enabled = false;
        interface_name = hostMeta.networkInterface;
        local_domain_name = "lan";
        dhcpv4 = {
          gateway_ip = hostMeta.gateway;
          subnet_mask = "255.255.255.0";
          range_start = hostMeta.adguardDhcpRange.start;
          range_end = hostMeta.adguardDhcpRange.end;
          lease_duration = 86400;
        };
      };
      querylog = {
        enabled = false;
        interval = "24h";
      };
      filtering.rewrites = [
        { domain = domain; answer = hostMeta.ip; enabled = true; }
        { domain = "*.${domain}"; answer = hostMeta.ip; enabled = true; }
      ];
      filters = [
        { enabled = true; id = 1; url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt"; name = "AdGuard DNS filter"; }
        { enabled = false; id = 2; url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_2.txt"; name = "AdAway Default Blocklist"; }
        { enabled = true; id = 1776125343; url = "https://small.oisd.nl/"; name = "OISD Small"; }
        { enabled = true; id = 1776125344; url = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/pro.plus.txt"; name = "HaGeZi Pro++"; }
        { enabled = true; id = 1776125345; url = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/tif.txt"; name = "HaGeZi TIF"; }
      ];
      user_rules = [
        "||darnobedienceupscale.com^"
        "||nublet.shop^"
        "||janitorprecisiontrio.com^"
        "||rhussvelter.com^"
        "||matarketogen.qpon^"
      ];
      trusted_proxies = [ "127.0.0.0/8" "::1/128" ];
    };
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
    };
    environment = {
      LLDAP_JWT_SECRET_FILE = config.sops.secrets.lldap-jwt-secret.path;
      LLDAP_LDAP_USER_PASS_FILE = config.sops.secrets.lldap-admin-password.path;
    };
    provision = {
      enable = true;
      adminPasswordFile = config.sops.secrets.lldap-admin-password.path;
      groups = [
        { name = "lldap_strict_readonly"; displayName = "LLDAP Read-Only"; }
        { name = "homelab_admins"; displayName = "Homelab Admins"; }
        { name = "media"; displayName = "Media Users"; }
        { name = "ai_users"; displayName = "Homelab AI Users"; }
      ];
      users = [
        {
          username = "primary";
          email = "primary@example.org";
          displayName = "Primary User";
          groups = [ "lldap_strict_readonly" "homelab_admins" "media" "ai_users" ];
          passwordFile = config.sops.secrets."lldap-user-primary-password".path;
        }
        {
          username = "secondary";
          email = "secondary@${domain}";
          displayName = "Secondary";
          groups = [ "homelab_admins" "media" "ai_users" ];
          passwordFile = config.sops.secrets."lldap-user-secondary-password".path;
        }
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
      } // lib.optionalAttrs customAutheliaLogin {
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
            subject = [ "group:homelab_admins" "group:media" ];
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
