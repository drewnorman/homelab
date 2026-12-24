{
  config,
  lib,
  pkgs,
  hostMeta,
  deployment,
  coreSettings,
  ...
}:

let
  inherit (coreSettings)
    domain
    enableTls
    externalScheme
    customAutheliaLogin
    local
    grafanaSocket
    grafanaHealthPort
    ;

  dashyConfig = import ./dashy-config.nix { inherit pkgs coreSettings; };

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

  mkVhost =
    {
      backend,
      sso ? false,
      aliases ? [ ],
    }:
    {
      serverAliases = aliases;
      extraConfig = lib.optionalString sso "error_page 401 = @authelia_login;";
      locations = lib.optionalAttrs sso autheliaLocations // {
        "/" = {
          proxyPass = "http://${backend}";
          proxyWebsockets = true;
          extraConfig = lib.optionalString sso autheliaGuard;
        };
      };
    }
    // lib.optionalAttrs enableTls {
      useACMEHost = domain;
      forceSSL = true;
    };

  mkAutheliaVhost =
    let
      backgroundPath = "/homelab-authelia-background.jpg";
      cssPath = "/homelab-authelia.css";
      base = mkVhost { backend = local.authelia; };
    in
    if !customAutheliaLogin then
      base
    else
      base
      // {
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

  mkJellyfinVhost =
    {
      backend,
      aliases ? [ ],
    }:
    let
      base = mkVhost { inherit backend aliases; };
    in
    base
    // {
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

  mkHomeAssistantVhost =
    { backend }:
    let
      base = mkVhost { inherit backend; };
    in
    base
    // {
      locations = base.locations // {
        "/" = base.locations."/" // {
          extraConfig = ''
            allow 127.0.0.1;
            allow ::1;
            allow ${hostMeta.trustedCidr};
            allow 100.64.0.0/10;
            allow fd7a:115c:a1e0::/48;
            deny all;
          '';
        };
      };
    };
in
{
  sops.secrets.cloudflare-dns-api-token = lib.mkIf enableTls {
    sopsFile = ../../secrets/edge.yaml;
    owner = "acme";
    group = "acme";
    restartUnits = [ "acme-${domain}.service" ];
  };

  security.acme = lib.mkIf enableTls {
    acceptTerms = true;
    defaults.email = deployment.acmeEmail;
    certs.${domain} = {
      domain = "*.${domain}";
      extraDomainNames = [ domain ];
      dnsProvider = "cloudflare";
      environmentFile = config.sops.secrets.cloudflare-dns-api-token.path;
      group = "nginx";
    };
  };
  systemd.services."acme-${domain}".serviceConfig.TimeoutStartSec = lib.mkIf enableTls "10min";

  systemd.services.nginx.serviceConfig.SupplementaryGroups = [ "grafana-proxy" ];

  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    recommendedOptimisation = true;
    recommendedGzipSettings = true;

    # Evaluate after auth_request has populated the trusted groups header.
    appendHttpConfig = ''
      map $auth_groups $open_webui_role {
        default user;
        "~(^|,)[[:space:]]*ai_admins[[:space:]]*(,|$)" admin;
      }
    '';

    virtualHosts = {
      "auth.${domain}" = mkAutheliaVhost // {
        serverAliases = [ "sso.${domain}" ];
      };
      "users.${domain}" = mkVhost { backend = local.lldapHttp; };
      "adguard.${domain}" = mkVhost {
        backend = local.adguard;
        sso = true;
        aliases = [ "dns.${domain}" ];
      };
      "${domain}" =
        (mkVhost {
          backend = local.dashy;
          sso = true;
        })
        // {
          locations =
            (mkVhost {
              backend = local.dashy;
              sso = true;
            }).locations
            // {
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
        aliases = [
          "status.${domain}"
          "logs.${domain}"
        ];
      };
      "grafana-health" = {
        listen = [
          {
            addr = "127.0.0.1";
            port = grafanaHealthPort;
          }
        ];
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
      "prometheus.${domain}" = mkVhost {
        backend = local.prometheus;
        sso = true;
        aliases = [ "metrics.${domain}" ];
      };
      "alerts.${domain}" = mkVhost {
        backend = local.alertmanager;
        sso = true;
      };
      "house.${domain}" = mkHomeAssistantVhost { backend = local.homeassistant; };
      "assistant.${domain}" = {
        locations."/".return = "308 ${externalScheme}://house.${domain}$request_uri";
      }
      // lib.optionalAttrs enableTls {
        useACMEHost = domain;
        forceSSL = true;
      };
      "cams.${domain}" = mkVhost {
        backend = local.frigate;
        sso = true;
      };
      "jellyfin.${domain}" = mkJellyfinVhost {
        backend = local.jellyfin;
        aliases = [ "watch.${domain}" ];
      };
      "jellyseerr.${domain}" = mkVhost {
        backend = local.jellyseerr;
        aliases = [ "catalog.${domain}" ];
      };
      "radarr.${domain}" = mkVhost {
        backend = local.radarr;
        sso = true;
        aliases = [ "movies.${domain}" ];
      };
      "sonarr.${domain}" = mkVhost {
        backend = local.sonarr;
        sso = true;
        aliases = [ "tv.${domain}" ];
      };
      "prowlarr.${domain}" = mkVhost {
        backend = local.prowlarr;
        sso = true;
        aliases = [ "indexers.${domain}" ];
      };
      "bazarr.${domain}" = mkVhost {
        backend = local.bazarr;
        sso = true;
        aliases = [ "subtitles.${domain}" ];
      };
      "qbittorrent.${domain}" = mkVhost {
        backend = local.qbittorrent;
        sso = true;
        aliases = [ "torrents.${domain}" ];
      };
      "ai.${domain}" =
        let
          base = mkVhost {
            backend = local.ai;
            sso = true;
          };
        in
        base
        // {
          locations = base.locations // {
            "/" = base.locations."/" // {
              extraConfig = autheliaGuard + ''
                proxy_set_header X-OpenWebUI-Role $open_webui_role;
              '';
            };
          };
        };
    };
  };
}
