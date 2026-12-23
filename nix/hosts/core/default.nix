{ config, lib, pkgs, pkgsJellyfin, hostMeta, ... }:

let
  domain = "lab.example.org";
  baseDn = "dc=lab,dc=example,dc=org";
  enableTls = true;
  syslogPort = 1514;
  netflowPort = 2055;
  netflowDirectory = "/var/lib/netflow";
  customAutheliaLogin = true;
  externalScheme = if enableTls then "https" else "http";
  piperVoice = "en_US-joe-medium";
  catTvDiscovery = pkgs.writers.writePython3Bin "cat-tv-discovery" {}
    (lib.removePrefix "#!/usr/bin/env python3\n"
      (builtins.readFile ../../modules/cat-tv-discovery.py));
  catTvPlaybackStatus = pkgs.writers.writePython3Bin "cat-tv-playback-status" {}
    (lib.removePrefix "#!/usr/bin/env python3\n"
      (builtins.readFile ../../modules/cat-tv-playback-status.py));
  catTvKnownHosts = pkgs.writeText "cat-tv-known-hosts"
    (lib.optionalString (hostMeta.catTv.hostKey != null)
      "${hostMeta.catTv.host} ${hostMeta.catTv.hostKey}\n");
  catTvQueueTemplate = ''
    {%- set ns = namespace(birder=[], handsome=[], paul=[], queue=[]) -%}
    {%- for id in [states('sensor.cat_tv_discovery')] + (state_attr('sensor.cat_tv_discovery', 'birder') or []) -%}
      {%- if id | regex_match('^[A-Za-z0-9_-]{11}$') and id not in ns.birder -%}
        {%- set ns.birder = ns.birder + [id] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- for id in state_attr('sensor.cat_tv_discovery', 'handsome') or [] -%}
      {%- if id | regex_match('^[A-Za-z0-9_-]{11}$') and id not in ns.handsome -%}
        {%- set ns.handsome = ns.handsome + [id] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- for id in state_attr('sensor.cat_tv_discovery', 'paul') or [] -%}
      {%- if id | regex_match('^[A-Za-z0-9_-]{11}$') and id not in ns.paul -%}
        {%- set ns.paul = ns.paul + [id] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- set ns.birder = ns.birder if ns.birder else ['ZSkNCbrGsgc'] -%}
    {%- set ns.handsome = ns.handsome if ns.handsome else ['A5JcZT5p240'] -%}
    {%- set ns.paul = ns.paul if ns.paul else ['Iaq44gkMRaU'] -%}
    {%- for index in range(6) -%}
      {%- for source in [ns.birder, ns.handsome, ns.paul] -%}
        {%- if index < source | count and source[index] not in ns.queue -%}
          {%- set ns.queue = ns.queue + [source[index]] -%}
        {%- endif -%}
      {%- endfor -%}
    {%- endfor -%}
    {{- ns.queue | join(',') -}}
  '';
  jellyfinLdapPluginVersion = "22.0.0.0";
  jellyfinLdapPluginZip = pkgs.fetchurl {
    url = "https://repo.jellyfin.org/files/plugin/ldap-authentication/ldap-authentication_${jellyfinLdapPluginVersion}.zip";
    hash = "sha256-wjhsABvkOcmUYoCgLWJhDynjJdQJToO9MSId4/eqIK4=";
  };
  jellyfinLdapConfig = pkgs.writers.writePython3Bin "jellyfin-ldap-config" {}
    (lib.removePrefix "#!/usr/bin/env python3\n"
      (builtins.readFile ../../modules/jellyfin-ldap-config.py));
  jellyfinEnhancedPluginVersion = "11.11.0.0";
  jellyfinEnhancedPluginZip = pkgs.fetchurl {
    url = "https://github.com/n00bcodr/Jellyfin-Enhanced/releases/download/${jellyfinEnhancedPluginVersion}/Jellyfin.Plugin.JellyfinEnhanced_10.11.0.zip";
    hash = "sha256-YmKWsQ4VyLO9cb2RxO2Q5A7TMq8BMWYcLsCEpoMGXNM=";
  };

  grafanaProxyDirectory = "/run/grafana/proxy";
  grafanaSocket = "${grafanaProxyDirectory}/grafana.sock";
  grafanaHealthPort = 13000;
  grafanaHealthUrl = "http://127.0.0.1:${toString grafanaHealthPort}/health";

  local = {
    adguard     = "127.0.0.1:3001";
    authelia    = "127.0.0.1:9091";
    lldapHttp   = "127.0.0.1:17170";
    lldapLdap   = "127.0.0.1:3890";
    loki        = "127.0.0.1:3100";
    prometheus  = "127.0.0.1:9090";
    alertmanager = "127.0.0.1:9093";
    homeassistant = "127.0.0.1:8123";
    frigate     = "127.0.0.1:8971";
    jellyfin    = "127.0.0.1:8096";
    jellyseerr  = "127.0.0.1:5055";
    radarr      = "127.0.0.1:7878";
    sonarr      = "127.0.0.1:8989";
    prowlarr    = "127.0.0.1:9696";
    bazarr      = "127.0.0.1:6767";
    qbittorrent = "127.0.0.1:8080";
    blackbox    = "127.0.0.1:9115";
    dashy       = "127.0.0.1:8082";
    ai          = "127.0.0.1:8083";
    aiGateway   = "127.0.0.1:8084";
  };

  openWebuiVersion = "0.14.3";
  openWebuiImage =
    "ghcr.io/open-webui/open-webui:v${openWebuiVersion}@sha256:49abb55aed2a250949a39c37078a997b8ab3df6a4dee1affc3e52f706349d076";
  gmailSecrets = ../../secrets/open-webui-gmail.yaml;
  gmailEnabled = builtins.pathExists gmailSecrets;
  openaiPolicyGateway = pkgs.writers.writePython3Bin "openai-policy-gateway" {
    flakeIgnore = [ "E501" ];
  }
    (lib.removePrefix "#!/usr/bin/env python3\n"
      (builtins.readFile ../../modules/openai-policy-gateway.py));
  yaml = pkgs.formats.yaml { };
  dashyCustomCss = ''
    :root {
      --primary: #2f855a;
      --success: #2f855a;
      --warning: #d69e2e;
      --danger: #c53030;
      --info: #3182ce;
      --neutral: #334155;
      --medium-grey: #334155;
      --dimming-factor: 0.9;
      --background: #f4f7fb;
      --background-darker: rgba(255, 255, 255, 0.92);
      --foreground: #17212b;
      --item-group-background: rgba(255, 255, 255, 0.88);
      --item-background: rgba(255, 255, 255, 0.94);
      --item-background-hover: #ffffff;
      --item-text-color: #17212b;
      --item-text-color-hover: #17212b;
      --item-group-heading-text-color: #17212b;
      --heading-text-color: #17212b;
      --nav-link-text-color: #17212b;
      --nav-link-background-color: rgba(255, 255, 255, 0.88);
      --nav-link-background-color-hover: #ffffff;
      --nav-link-border-color: rgba(23, 33, 43, 0.16);
      --nav-link-border-color-hover: rgba(47, 133, 90, 0.42);
      --widget-text-color: #17212b;
      --widget-background-color: rgba(255, 255, 255, 0.94);
      --widget-accent-color: #2f855a;
      --status-check-tooltip-background: #ffffff;
      --status-check-tooltip-color: #17212b;
      --curve-factor: 8px;
    }

    html {
      background: #f4f7fb !important;
    }

    html body {
      min-height: 100vh;
      background: transparent !important;
      color: #17212b;
    }

    body::before {
      content: "";
      position: fixed;
      inset: -16px;
      z-index: 0;
      pointer-events: none;
      background:
        linear-gradient(rgba(244, 247, 251, 0.56), rgba(244, 247, 251, 0.76)),
        url("/homelab-background.jpg") center bottom / cover no-repeat;
      filter: blur(6px);
      transform: scale(1.02);
    }

    #app {
      position: relative;
      z-index: 1;
      min-height: 100vh;
    }

    #dashy,
    .home {
      background: transparent !important;
    }

    header {
      background: rgba(255, 255, 255, 0.76) !important;
      backdrop-filter: blur(8px);
      color: #17212b !important;
    }

    button.options-trigger {
      background: rgba(255, 255, 255, 0.88) !important;
      border: 1px solid rgba(23, 33, 43, 0.16) !important;
      color: #17212b !important;
    }

    .options-outer {
      border-radius: 0 !important;
    }

    .options-panel .section.view-switch-row {
      display: none !important;
    }

    .search-wrap .web-search-note {
      display: none !important;
    }

    .home .item-group-container.orientation-auto > :is(.section_manage, .section_admin) {
      grid-column: 1 / -1;
    }

    .home .there-are-items.inner-size-medium {
      grid-template-columns: repeat(auto-fit, minmax(min(9rem, 100%), 1fr));
    }

    .home .item.size-medium .tile-title {
      display: block;
      height: auto;
      min-height: 1.875rem;
      /* Override the theme's fixed title width and clear the status indicator. */
      max-width: min(12rem, calc(100% - 2.75rem)) !important;
    }

    .home .item.size-medium .tile-title .text {
      font-size: 1rem;
      white-space: normal;
      overflow-wrap: anywhere;
      text-overflow: clip;
    }

    .status-pill {
      border-radius: 999px !important;
      padding: 0.16rem 0.55rem !important;
      letter-spacing: 0 !important;
      box-shadow: 0 0 0 2px rgba(255, 255, 255, 0.86), 0 4px 12px rgba(12, 20, 28, 0.24);
    }

    .status-pill.status-valid {
      background: #2f855a !important;
      color: #ffffff !important;
    }

    .status-pill.status-error {
      background: #c53030 !important;
      color: #ffffff !important;
    }

    .status-pill.status-loading,
    .status-pill.status-unknown {
      background: #edf2f7 !important;
      color: #17212b !important;
    }
  '';
  dashyConfig = yaml.generate "dashy-conf.yml" {
    pageInfo = {
      title = "Lab";
      description = "Service health, metrics, and local tools";
      logo = "/homelab-logo.png";
      favicon = "/homelab-logo.png";
      color = "#2f855a";
      navLinks = [
        {
          title = "Status";
          path = "https://grafana.${domain}/d/homelab-overview/homelab-overview";
          target = "newtab";
        }
        {
          title = "Alerts";
          path = "https://alerts.${domain}/";
          target = "newtab";
        }
        {
          title = "Metrics";
          path = "https://prometheus.${domain}/";
          target = "newtab";
        }
      ];
    };
    appConfig = {
      theme = "minimal-light";
      layout = "auto";
      colCount = 4;
      iconSize = "medium";
      contentMaxWidth = "1480px";
      defaultOpeningMethod = "newtab";
      language = "en";
      statusCheck = true;
      statusCheckInterval = 60;
      statusCheckAccessibility = true;
      enableFontAwesome = true;
      faviconApi = "local";
      preventWriteToDisk = true;
      preventLocalSave = true;
      disableConfiguration = true;
      disableUpdateChecks = true;
      customCss = dashyCustomCss;
      hideComponents = {
        hideFooter = true;
        hideSettings = true;
      };
    };
    sections = [
      {
        name = "Home";
        icon = "fas fa-house-user";
        displayData = {
          cols = 2;
          itemSize = "medium";
          color = "rgba(255, 255, 255, 0.88)";
          customStyles = "border: 1px solid rgba(23, 33, 43, 0.12); box-shadow: 0 18px 48px rgba(23, 33, 43, 0.14); color: #17212b; backdrop-filter: blur(6px);";
        };
        items = [
          {
            title = "Home Assistant";
            description = "House automation and voice tools";
            icon = "fas fa-home";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://house.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.homeassistant}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "Cameras";
            description = "Live views and recent detected activity";
            icon = "fas fa-video";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://cams.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.frigate}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
        ];
      }
      {
        name = "Media";
        icon = "fas fa-play";
        displayData = {
          cols = 2;
          itemSize = "medium";
          color = "rgba(255, 255, 255, 0.88)";
          customStyles = "border: 1px solid rgba(23, 33, 43, 0.12); box-shadow: 0 18px 48px rgba(23, 33, 43, 0.14); color: #17212b; backdrop-filter: blur(6px);";
        };
        items = [
          {
            title = "Jellyfin";
            description = "Movies, shows, and music";
            icon = "fas fa-tv";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://watch.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.jellyfin}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "Jellyseerr";
            description = "Media requests";
            icon = "fas fa-ticket-alt";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://catalog.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.jellyseerr}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
        ];
      }
      {
        name = "Manage";
        icon = "fas fa-sliders";
        displayData = {
          cols = 4;
          itemSize = "medium";
          color = "rgba(255, 255, 255, 0.88)";
          customStyles = "border: 1px solid rgba(23, 33, 43, 0.12); box-shadow: 0 18px 48px rgba(23, 33, 43, 0.14); color: #17212b; backdrop-filter: blur(6px);";
        };
        items = [
          {
            title = "Radarr";
            description = "Movie automation";
            icon = "fas fa-film";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://movies.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.radarr}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "Sonarr";
            description = "TV automation";
            icon = "fas fa-video";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://tv.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.sonarr}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "Prowlarr";
            description = "Indexer management";
            icon = "fas fa-search";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://indexers.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.prowlarr}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "Bazarr";
            description = "Subtitle automation";
            icon = "fas fa-closed-captioning";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://subtitles.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.bazarr}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "qBittorrent";
            description = "Download client";
            icon = "fas fa-download";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://torrents.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.qbittorrent}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
        ];
      }
      {
        name = "Admin";
        icon = "fas fa-lock";
        displayData = {
          cols = 4;
          itemSize = "medium";
          color = "rgba(255, 255, 255, 0.88)";
          customStyles = "border: 1px solid rgba(23, 33, 43, 0.12); box-shadow: 0 18px 48px rgba(23, 33, 43, 0.14); color: #17212b; backdrop-filter: blur(6px);";
        };
        items = [
          {
            title = "Grafana";
            description = "Dashboards and service status";
            icon = "fas fa-chart-line";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://grafana.${domain}/";
            statusCheck = true;
            statusCheckUrl = grafanaHealthUrl;
            statusCheckAcceptCodes = "200";
          }
          {
            title = "Logs";
            description = "Live service log search";
            icon = "fas fa-stream";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://logs.${domain}/explore?left=%7B%22datasource%22:%22loki%22,%22queries%22:%5B%7B%22expr%22:%22%7Bjob%3D%5C%22systemd-journal%5C%22%7D%22%7D%5D,%22range%22:%7B%22from%22:%22now-15m%22,%22to%22:%22now%22%7D%7D";
            statusCheck = true;
            statusCheckUrl = grafanaHealthUrl;
            statusCheckAcceptCodes = "200";
          }
          {
            title = "Prometheus";
            description = "Metrics and alerts";
            icon = "fas fa-database";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://prometheus.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.prometheus}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "Alertmanager";
            description = "Alert routing";
            icon = "fas fa-bell";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://alerts.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.alertmanager}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "AdGuard";
            description = "DNS filtering";
            icon = "fas fa-shield-alt";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://dns.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.adguard}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
          {
            title = "LLDAP";
            description = "Users and groups";
            icon = "fas fa-users";
            color = "#17212b";
            backgroundColor = "rgba(255, 255, 255, 0.94)";
            url = "https://users.${domain}/";
            statusCheck = true;
            statusCheckUrl = "http://${local.lldapHttp}/";
            statusCheckAllowInsecure = true;
            statusCheckAcceptCodes = "200,204,301,302,401,403";
          }
        ];
      }
    ];
  };

  mediaGroup = 1000;

  externalStorage = {
    enable = true;
    device = "/dev/disk/by-uuid/00000000-0000-0000-0000-000000000000";
    mountPoint = "/srv/storage/external";
    fsType = "ext4";
    options = [
      "nofail"
      "x-systemd.automount"
    ];
    media = {
      mountPoint = "/srv/media";
      source = "/srv/storage/external/media";
      fsType = "ext4";
      options = [
        "bind"
        "nofail"
        "x-systemd.requires-mounts-for=/srv/storage/external"
      ];
    };
    downloads = {
      mountPoint = "/srv/downloads";
      source = "/srv/storage/external/downloads";
      fsType = "ext4";
      options = [
        "bind"
        "nofail"
        "x-systemd.requires-mounts-for=/srv/storage/external"
      ];
    };
  };

  externalStoragePermissions = pkgs.writeShellApplication {
    name = "external-storage-permissions";
    runtimeInputs = [ pkgs.coreutils pkgs.findutils ];
    text = ''
      set -euo pipefail

      for path in /srv/media /srv/downloads; do
        [ -d "$path" ] || continue
        chown -R root:media "$path"
        find "$path" -type d -exec chmod 2775 {} +
        find "$path" -type f -exec chmod g+rw {} +
      done
    '';
  };

  # Keep Frigate's broker access scoped to its address on the default Podman bridge.
  frigateContainerIp = "198.51.100.250";
  frigateConfig = pkgs.writeText "frigate-config.yml" (
    lib.replaceStrings
      [ "@MQTT_HOST@" "@CAMERA_1_HOST@" "@CAMERA_2_HOST@" "@PAN_V2_HOST@" ]
      [
        hostMeta.ip
        hostMeta.frigate.camera1
        hostMeta.frigate.camera2
        (hostMeta.frigate.panV2 or (throw "Set frigate.panV2 to the Pan v2 DHCP reservation in the household network configuration."))
      ]
      (builtins.readFile ../../assets/frigate/config.yml)
  );
  frigatePrepare = pkgs.writeShellApplication {
    name = "frigate-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.util-linux ];
    text = ''
      set -euo pipefail
      actual_uuid="$(findmnt -nr -M /srv/storage/external -t ext4 -o UUID || true)"
      if [ "$actual_uuid" != "${lib.removePrefix "/dev/disk/by-uuid/" externalStorage.device}" ]; then
        echo "Frigate recordings require the expected external SSD mount" >&2
        exit 1
      fi
      install -d -m 0700 /srv/storage/external/cameras/frigate
      install -d -m 0700 /var/lib/frigate/config
      install -m 0600 ${frigateConfig} /var/lib/frigate/config/config.yml
    '';
  };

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

  jellyfinLdapSetup = pkgs.writeShellApplication {
    name = "jellyfin-ldap-setup";
    runtimeInputs = [ pkgs.coreutils pkgs.gnused pkgs.python3 pkgs.unzip ];
    text = ''
      set -euo pipefail

      plugin_dir="/var/lib/jellyfin/plugins/LDAP Authentication_${jellyfinLdapPluginVersion}"
      config_dir="/var/lib/jellyfin/plugins/configurations"
      system_config="/var/lib/jellyfin/config/system.xml"
      tmp="$(mktemp -d)"
      trap 'rm -rf "$tmp"' EXIT

      install -d -o jellyfin -g media -m 0700 /var/lib/jellyfin/plugins "$config_dir"
      for existing_plugin in /var/lib/jellyfin/plugins/LDAP\ Authentication_*; do
        [ -e "$existing_plugin" ] || continue
        [ "$existing_plugin" = "$plugin_dir" ] && continue
        rm -rf "$existing_plugin"
      done
      unzip -oq ${jellyfinLdapPluginZip} -d "$tmp"
      rm -rf "$plugin_dir"
      install -d -o jellyfin -g media -m 0700 "$plugin_dir"
      cp -R "$tmp"/. "$plugin_dir"/
      chown -R jellyfin:media "$plugin_dir"
      chmod -R u=rwX,go= "$plugin_dir"

      export LLDAP_ADMIN_PASSWORD_FILE="${config.sops.secrets.lldap-admin-password.path}"
      ${jellyfinLdapConfig}/bin/jellyfin-ldap-config \
        --config-file "$config_dir/LDAP-Auth.xml" \
        --bind-password-file "$LLDAP_ADMIN_PASSWORD_FILE" \
        --base-dn "${baseDn}" \
        --password-reset-url "https://users.${domain}"

      python3 - <<'PY'
      import xml.etree.ElementTree as ET
      from pathlib import Path

      system_config = Path("/var/lib/jellyfin/config/system.xml")
      if system_config.exists():
          system_tree = ET.parse(system_config)
          system_root = system_tree.getroot()
          wizard = system_root.find("IsStartupWizardCompleted")
          if wizard is None:
              wizard = ET.SubElement(system_root, "IsStartupWizardCompleted")
          wizard.text = "true"
          ET.indent(system_tree, space="  ")
          system_tree.write(system_config, encoding="utf-8", xml_declaration=True)
      PY

      chown jellyfin:media "$config_dir/LDAP-Auth.xml" "$system_config"
      chmod 0600 "$config_dir/LDAP-Auth.xml" "$system_config"
    '';
  };

  jellyfinEnhancedSetup = pkgs.writeShellApplication {
    name = "jellyfin-enhanced-setup";
    runtimeInputs = [ pkgs.coreutils pkgs.findutils pkgs.python3 pkgs.unzip ];
    text = ''
      set -euo pipefail

      plugin_dir="/var/lib/jellyfin/plugins/Jellyfin Enhanced_${jellyfinEnhancedPluginVersion}"
      config_dir="/var/lib/jellyfin/plugins/configurations"
      config_file="$config_dir/Jellyfin.Plugin.JellyfinEnhanced.xml"
      jellyseerr_settings="/var/lib/private/jellyseerr/config/settings.json"
      tmp="$(mktemp -d)"
      trap 'rm -rf "$tmp"' EXIT

      install -d -o jellyfin -g media -m 0700 /var/lib/jellyfin/plugins "$config_dir"
      for existing_plugin in /var/lib/jellyfin/plugins/Jellyfin\ Enhanced_*; do
        [ -e "$existing_plugin" ] || continue
        [ "$existing_plugin" = "$plugin_dir" ] && continue
        rm -rf "$existing_plugin"
      done

      unzip -oq ${jellyfinEnhancedPluginZip} -d "$tmp"
      rm -rf "$plugin_dir"
      install -d -o jellyfin -g media -m 0700 "$plugin_dir"
      cp -R "$tmp"/. "$plugin_dir"/
      chown -R jellyfin:media "$plugin_dir"
      chmod -R u=rwX,go= "$plugin_dir"

      JELLYSEERR_API_KEY=""
      if [ -f "$jellyseerr_settings" ]; then
        JELLYSEERR_API_KEY="$(python3 - <<'PY'
      import json
      from pathlib import Path

      settings = Path("/var/lib/private/jellyseerr/config/settings.json")
      try:
          data = json.loads(settings.read_text(encoding="utf-8"))
      except (OSError, json.JSONDecodeError):
          print("")
      else:
          print(data.get("main", {}).get("apiKey", ""))
      PY
      )"
      fi
      export JELLYSEERR_API_KEY

      python3 - <<'PY'
      import os
      import xml.etree.ElementTree as ET
      from pathlib import Path

      values = {
          "JellyseerrEnabled": "true",
          "JellyseerrShowSearchResults": "true",
          "JellyseerrShowReportButton": "false",
          "JellyseerrShowIssueIndicator": "true",
          "JellyseerrEnable4KRequests": "false",
          "JellyseerrEnable4KTvRequests": "false",
          "JellyseerrShowAdvanced": "false",
          "JellyseerrShowQuotaInfo": "true",
          "JellyseerrShowSimilar": "true",
          "JellyseerrShowRecommended": "true",
          "JellyseerrShowRequestMoreOnSeries": "true",
          "JellyseerrShowNetworkDiscovery": "true",
          "JellyseerrShowGenreDiscovery": "true",
          "JellyseerrShowTagDiscovery": "true",
          "JellyseerrShowPersonDiscovery": "true",
          "JellyseerrShowCollectionDiscovery": "true",
          "JellyseerrExcludeLibraryItems": "true",
          "JellyseerrExcludeBlocklistedItems": "false",
          "JellyseerrUseMoreInfoModal": "false",
          "JellyseerrUrls": "https://catalog.${domain}",
          "JellyseerrApiKey": os.environ.get("JELLYSEERR_API_KEY", ""),
          "JellyseerrUrlMappings": "",
          "JellyseerrAutoImportUsers": "true",
          "JellyseerrImportBlockedUsers": "",
          "JellyseerrDisableCache": "false",
          "JellyseerrResponseCacheTtlMinutes": "10",
          "JellyseerrUserIdCacheTtlMinutes": "30",
          "TriggerSeerrScanOnItemAdded": "true",
          "SeerrScanDebounceSeconds": "60",
          "AddRequestedMediaToWatchlist": "true",
          "SyncJellyseerrWatchlist": "false",
          "PreventWatchlistReAddition": "true",
          "WatchlistMemoryRetentionDays": "365",
          "ShowCollectionsInSearch": "true",
      }

      root = ET.Element(
          "PluginConfiguration",
          {
              "xmlns:xsi": "http://www.w3.org/2001/XMLSchema-instance",
              "xmlns:xsd": "http://www.w3.org/2001/XMLSchema",
          },
      )
      for key, value in values.items():
          child = ET.SubElement(root, key)
          child.text = value

      config_file = Path("/var/lib/jellyfin/plugins/configurations/Jellyfin.Plugin.JellyfinEnhanced.xml")
      tree = ET.ElementTree(root)
      ET.indent(tree, space="  ")
      tree.write(config_file, encoding="utf-8", xml_declaration=True)
      PY

      chown jellyfin:media "$config_file"
      chmod 0600 "$config_file"
    '';
  };

  prometheusDatasource = { type = "prometheus"; uid = "prometheus"; };
  mkTarget = expr: { inherit expr; refId = "A"; };
  mkPanel = id: type: title: gridPos: expr: extra: {
    inherit id type title gridPos;
    datasource = prometheusDatasource;
    targets = [ (mkTarget expr) ];
  } // extra;
  mkDashboard = uid: title: panels: extra: pkgs.writeText "${uid}.json" (builtins.toJSON ({
    inherit uid title panels;
    tags = [ "homelab" "monitoring" ];
    timezone = "browser";
    refresh = "30s";
    schemaVersion = 39;
    version = 1;
    time = {
      from = "now-6h";
      to = "now";
    };
  } // extra));
  networkMonitoring = import ./network-monitoring.nix {
    inherit lib hostMeta domain mkPanel mkDashboard;
    inherit (local) blackbox;
  };
  dashboardDir = pkgs.linkFarm "homelab-grafana-dashboards" ([
    {
      name = "homelab-overview.json";
      path = mkDashboard "homelab-overview" "Homelab Overview" [
        (mkPanel 1 "stat" "Critical Alerts" { h = 4; w = 6; x = 0; y = 0; } "count(ALERTS{alertstate=\"firing\",severity=\"critical\"})" {})
        (mkPanel 2 "stat" "Warning Alerts" { h = 4; w = 6; x = 6; y = 0; } "count(ALERTS{alertstate=\"firing\",severity=\"warning\"})" {})
        (mkPanel 3 "stat" "Services Down" { h = 4; w = 6; x = 12; y = 0; } "count(probe_success{job=\"blackbox\"} == 0)" {})
        (mkPanel 4 "stat" "TLS Days Remaining" { h = 4; w = 6; x = 18; y = 0; } "(min(probe_ssl_earliest_cert_expiry{job=\"blackbox\"}) - time()) / 86400" { fieldConfig.defaults.unit = "d"; })
        (mkPanel 5 "table" "Service Status" { h = 8; w = 12; x = 0; y = 4; } "probe_success{job=\"blackbox\"}" {})
        (mkPanel 6 "timeseries" "HTTP Latency" { h = 8; w = 12; x = 12; y = 4; } "probe_duration_seconds{job=\"blackbox\"}" { fieldConfig.defaults.unit = "s"; })
        (mkPanel 7 "timeseries" "Key Filesystem Usage" { h = 8; w = 12; x = 0; y = 12; } "100 * (1 - (node_filesystem_avail_bytes{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\",fstype!=\"rootfs\"} / node_filesystem_size_bytes{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\",fstype!=\"rootfs\"}))" { fieldConfig.defaults.unit = "percent"; })
        (mkPanel 8 "table" "Failed Systemd Units" { h = 8; w = 12; x = 12; y = 12; } "node_systemd_unit_state{job=\"node\",host=\"core\",state=\"failed\"}" {})
      ] { links = [ (networkMonitoring.dashboardLink "network-overview" "Network Overview") ]; };
    }
    {
      name = "homelab-host-health.json";
      path = mkDashboard "homelab-host-health" "Host Health" [
        (mkPanel 1 "timeseries" "CPU Busy" { h = 8; w = 12; x = 0; y = 0; } "100 * (1 - avg(rate(node_cpu_seconds_total{job=\"node\",mode=\"idle\",host=\"core\"}[5m])))" { fieldConfig.defaults.unit = "percent"; })
        (mkPanel 2 "timeseries" "Memory Used" { h = 8; w = 12; x = 12; y = 0; } "100 * (1 - (node_memory_MemAvailable_bytes{job=\"node\",host=\"core\"} / node_memory_MemTotal_bytes{job=\"node\",host=\"core\"}))" { fieldConfig.defaults.unit = "percent"; })
        (mkPanel 3 "timeseries" "Load Average" { h = 8; w = 12; x = 0; y = 8; } "node_load1{job=\"node\",host=\"core\"}" {})
        (mkPanel 4 "timeseries" "Memory Pressure (Full Stalls)" { h = 8; w = 12; x = 12; y = 8; } "rate(node_pressure_memory_stalled_seconds_total{job=\"node\",host=\"core\"}[5m])" { fieldConfig.defaults.unit = "percentunit"; })
        (mkPanel 5 "timeseries" "Disk IO Time" { h = 8; w = 12; x = 0; y = 16; } "rate(node_disk_io_time_seconds_total{job=\"node\",host=\"core\"}[5m])" { fieldConfig.defaults.unit = "percentunit"; })
        (mkPanel 6 "timeseries" "Network Throughput" { h = 8; w = 12; x = 12; y = 16; } "rate(node_network_receive_bytes_total{job=\"node\",host=\"core\",device!~\"lo|veth.*|docker.*|br-.*\"}[5m]) + rate(node_network_transmit_bytes_total{job=\"node\",host=\"core\",device!~\"lo|veth.*|docker.*|br-.*\"}[5m])" { fieldConfig.defaults.unit = "Bps"; })
        (mkPanel 7 "timeseries" "Service Memory (Anonymous + Shared)" { h = 10; w = 24; x = 0; y = 24; } "" {
          fieldConfig.defaults.unit = "bytes";
          description = "Excludes disk cache. The FFmpeg line is a subset of Frigate, measured from process RSS.";
          targets = [
            { refId = "A"; legendFormat = "{{service}}"; expr = ''sum by (service) (homelab_service_memory_bytes{job="node",host="core",kind=~"anon|shmem"})''; }
            { refId = "B"; legendFormat = "frigate / FFmpeg (anonymous)"; expr = ''homelab_frigate_ffmpeg_anonymous_bytes{job="node",host="core"}''; }
          ];
        })
        (mkPanel 8 "timeseries" "Service Memory (Including Cache)" { h = 10; w = 24; x = 0; y = 34; } "" {
          fieldConfig.defaults.unit = "bytes";
          targets = [
            { refId = "A"; legendFormat = "{{service}}"; expr = ''homelab_service_memory_current_bytes{job="node",host="core"}''; }
          ];
        })
      ] {};
    }
    {
      name = "homelab-service-health.json";
      path = mkDashboard "homelab-service-health" "Service Health" [
        (mkPanel 1 "table" "Endpoint Status" { h = 8; w = 24; x = 0; y = 0; } "probe_success{job=\"blackbox\"}" {})
        (mkPanel 2 "timeseries" "Endpoint Latency" { h = 8; w = 12; x = 0; y = 8; } "probe_duration_seconds{job=\"blackbox\"}" { fieldConfig.defaults.unit = "s"; })
        (mkPanel 3 "timeseries" "HTTP Status Codes" { h = 8; w = 12; x = 12; y = 8; } "probe_http_status_code{job=\"blackbox\"}" {})
        (mkPanel 4 "timeseries" "TLS Expiry Days" { h = 8; w = 24; x = 0; y = 16; } "(probe_ssl_earliest_cert_expiry{job=\"blackbox\"} - time()) / 86400" { fieldConfig.defaults.unit = "d"; })
      ] {};
    }
    {
      name = "homelab-storage-media.json";
      path = mkDashboard "homelab-storage-media" "Storage & Media" [
        (mkPanel 1 "timeseries" "Filesystem Usage" { h = 8; w = 12; x = 0; y = 0; } "100 * (1 - (node_filesystem_avail_bytes{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\",fstype!=\"rootfs\"} / node_filesystem_size_bytes{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\",fstype!=\"rootfs\"}))" { fieldConfig.defaults.unit = "percent"; })
        (mkPanel 2 "timeseries" "Inode Usage" { h = 8; w = 12; x = 12; y = 0; } "100 * (1 - (node_filesystem_files_free{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\"} / node_filesystem_files{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\"}))" { fieldConfig.defaults.unit = "percent"; })
        (mkPanel 3 "table" "Read-only Mounts" { h = 8; w = 12; x = 0; y = 8; } "node_filesystem_readonly{job=\"node\",host=\"core\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\"}" {})
        (mkPanel 4 "timeseries" "Disk Read/Write" { h = 8; w = 12; x = 12; y = 8; } "rate(node_disk_read_bytes_total{job=\"node\",host=\"core\"}[5m]) + rate(node_disk_written_bytes_total{job=\"node\",host=\"core\"}[5m])" { fieldConfig.defaults.unit = "Bps"; })
      ] {};
    }
  ] ++ networkMonitoring.dashboards);
in
{
  imports = [ ../../modules/service-memory.nix ];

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

  users.groups.media = { gid = mediaGroup; };
  users.groups.lldap-secrets = {};
  users.groups.openai-gateway = {};
  users.users.openai-gateway = {
    isSystemUser = true;
    group = "openai-gateway";
  };

  fileSystems = lib.optionalAttrs externalStorage.enable {
    ${externalStorage.mountPoint} = {
      device = externalStorage.device;
      fsType = externalStorage.fsType;
      options = externalStorage.options;
    };
    ${externalStorage.media.mountPoint} = {
      device = externalStorage.media.source;
      fsType = "none";
      options = externalStorage.media.options;
    };
    ${externalStorage.downloads.mountPoint} = {
      device = externalStorage.downloads.source;
      fsType = "none";
      options = externalStorage.downloads.options;
    };
  };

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

  systemd.services.external-storage-permissions = lib.mkIf externalStorage.enable {
    description = "Normalize external media SSD ownership";
    after = [
      "srv-media.mount"
      "srv-downloads.mount"
    ];
    requires = [
      "srv-media.mount"
      "srv-downloads.mount"
    ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${externalStoragePermissions}/bin/external-storage-permissions";
    };
  };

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
  sops.secrets.slack-webhook-url = {
    sopsFile = ../../secrets/edge.yaml;
    owner = "prometheus";
    group = "prometheus";
    mode = "0440";
    restartUnits = [ "alertmanager.service" ];
  };
  sops.secrets.grafana-secret-key = {
    sopsFile = ../../secrets/edge.yaml;
    owner = "grafana";
    group = "grafana";
    mode = "0400";
    restartUnits = [ "grafana.service" ];
  };
  sops.secrets.network-snmp-exporter-env = lib.mkIf networkMonitoring.snmp.enable {
    sopsFile = ../../secrets/network-snmp.enc;
    format = "binary";
    restartUnits = [ "prometheus-snmp-exporter.service" ];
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
  sops.secrets.home-assistant-primary-password = {
    sopsFile = ../../secrets/lldap.yaml;
    key = "lldap-user-primary-password";
    owner = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.home-assistant-secondary-password = {
    sopsFile = ../../secrets/lldap.yaml;
    key = "lldap-user-secondary-password";
    owner = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.household-automations = {
    sopsFile = ../../secrets/household-automations.enc;
    format = "binary";
    owner = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.household-status = {
    sopsFile = ../../secrets/household-status.enc;
    format = "binary";
    owner = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.youtube-data-api-key = {
    sopsFile = ../../secrets/youtube.yaml;
    owner = "hass";
    group = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.cat-tv-status-key = {
    sopsFile = ../../secrets/cat-tv-status.yaml;
    owner = "hass";
    group = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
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
  sops.secrets.bazarr-opensubtitlescom-username = {
    sopsFile = ../../secrets/bazarr.yaml;
    owner = "bazarr";
    group = "bazarr";
    mode = "0400";
    restartUnits = [ "bazarr.service" ];
  };
  sops.secrets.bazarr-opensubtitlescom-password = {
    sopsFile = ../../secrets/bazarr.yaml;
    owner = "bazarr";
    group = "bazarr";
    mode = "0400";
    restartUnits = [ "bazarr.service" ];
  };
  sops.secrets.openai-api-key = {
    sopsFile = ../../secrets/open-webui.yaml;
    owner = "openai-gateway";
    group = "openai-gateway";
    mode = "0400";
    restartUnits = [
      "openai-policy-gateway.service"
      "podman-open-webui.service"
    ];
  };
  sops.secrets.open-webui-secret-key = {
    sopsFile = ../../secrets/open-webui.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-open-webui.service" ];
  };
  sops.secrets.gmail-mcp-client-id = lib.mkIf gmailEnabled {
    sopsFile = gmailSecrets;
    restartUnits = [ "podman-open-webui.service" ];
  };
  sops.secrets.gmail-mcp-client-secret = lib.mkIf gmailEnabled {
    sopsFile = gmailSecrets;
    restartUnits = [ "podman-open-webui.service" ];
  };
  sops.templates."open-webui.env" = {
    owner = "root";
    mode = "0400";
    content = ''
      WEBUI_SECRET_KEY=${config.sops.placeholder.open-webui-secret-key}
    '' + lib.optionalString gmailEnabled ''
      GMAIL_MCP_CLIENT_ID=${config.sops.placeholder.gmail-mcp-client-id}
      GMAIL_MCP_CLIENT_SECRET=${config.sops.placeholder.gmail-mcp-client-secret}
    '';
  };
  sops.secrets.frigate-cam1-rtsp-user = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-cam1-rtsp-password = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-cam2-rtsp-user = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-cam2-rtsp-password = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-pan-v2-rtsp-user = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-pan-v2-rtsp-password = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.mqtt-home-assistant-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" ];
  };
  sops.secrets.mqtt-frigate-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" "podman-frigate.service" ];
  };
  sops.secrets.mqtt-cam1-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" ];
  };
  sops.secrets.mqtt-cam2-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" ];
  };
  sops.secrets.mqtt-pan-v2-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" ];
  };
  sops.templates."frigate.env" = {
    owner = "root";
    mode = "0400";
    content = ''
      FRIGATE_CAM1_RTSP_USER=${config.sops.placeholder.frigate-cam1-rtsp-user}
      FRIGATE_CAM1_RTSP_PASSWORD=${config.sops.placeholder.frigate-cam1-rtsp-password}
      FRIGATE_CAM2_RTSP_USER=${config.sops.placeholder.frigate-cam2-rtsp-user}
      FRIGATE_CAM2_RTSP_PASSWORD=${config.sops.placeholder.frigate-cam2-rtsp-password}
      FRIGATE_PAN_V2_RTSP_USER=${config.sops.placeholder.frigate-pan-v2-rtsp-user}
      FRIGATE_PAN_V2_RTSP_PASSWORD=${config.sops.placeholder.frigate-pan-v2-rtsp-password}
      FRIGATE_MQTT_PASSWORD=${config.sops.placeholder.mqtt-frigate-password}
    '';
  };

  systemd.services.openai-policy-gateway = {
    description = "Fail-closed OpenAI Responses policy gateway";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment = {
      LISTEN_HOST = "127.0.0.1";
      LISTEN_PORT = "8084";
      OPENAI_API_KEY_FILE = config.sops.secrets.openai-api-key.path;
      ENABLE_GMAIL = lib.boolToString gmailEnabled;
    };
    serviceConfig = {
      Type = "simple";
      ExecStart = "${openaiPolicyGateway}/bin/openai-policy-gateway";
      Restart = "on-failure";
      RestartSec = "5s";
      User = "openai-gateway";
      Group = "openai-gateway";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
    };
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

  services.mosquitto = {
    enable = true;
    listeners = [{
      address = hostMeta.ip;
      port = 1883;
      users = {
        homeassistant = {
          passwordFile = config.sops.secrets.mqtt-home-assistant-password.path;
          acl = [ "readwrite #" ];
        };
        frigate = {
          passwordFile = config.sops.secrets.mqtt-frigate-password.path;
          acl = [ "readwrite frigate/#" ];
        };
        thingino_cam_1 = {
          passwordFile = config.sops.secrets.mqtt-cam1-password.path;
          acl = [ "readwrite homeassistant/#" "readwrite cameras/#" ];
        };
        thingino_cam_2 = {
          passwordFile = config.sops.secrets.mqtt-cam2-password.path;
          acl = [ "readwrite homeassistant/#" "readwrite cameras/#" ];
        };
        pan_v2_1 = {
          passwordFile = config.sops.secrets.mqtt-pan-v2-password.path;
          acl = [ "readwrite homeassistant/#" "readwrite cameras/#" ];
        };
      };
      settings.allow_anonymous = false;
    }];
  };
  services.home-assistant = {
    enable = true;
    openFirewall = false;
    extraComponents = [
      "assist_pipeline"
      "assist_satellite"
      "conversation"
      "command_line"
      "default_config"
      "homekit"
      "intent_script"
      "litterrobot"
      "media_source"
      "mobile_app"
      "mqtt"
      "persistent_notification"
      "roborock"
      "rest"
      "script"
      "stream"
      "template"
      "timer"
      "wake_on_lan"
      "wake_word"
      "webostv"
      "wyoming"
    ];
    customComponents = [ pkgs.home-assistant-custom-components.frigate ];
    config = {
      homeassistant = {
        name = "House";
        time_zone = config.time.timeZone;
        unit_system = "us_customary";
      };
      http = {
        server_host = "127.0.0.1";
        server_port = 8123;
        use_x_forwarded_for = true;
        trusted_proxies = [
          "127.0.0.1"
          "::1"
        ];
      };
      mobile_app = {};
      stream = {};
      lovelace.dashboards."household-status" = {
        mode = "yaml";
        filename = "household-status.yaml";
        title = "Household";
        icon = "mdi:home-heart";
        show_in_sidebar = true;
      };
      automation = "!include automations.yaml";
      "automation household" = "!include household-automations.yaml";
      wake_on_lan = {};
      command_line = [
        {
          sensor = {
            name = "Cat TV Discovery";
            unique_id = "cat_tv_discovery";
            command = "${catTvDiscovery}/bin/cat-tv-discovery ${config.sops.secrets.youtube-data-api-key.path}";
            command_timeout = 45;
            scan_interval = 3600;
            value_template = "{{ value_json.latest }}";
            json_attributes = [ "birder" "handsome" "paul" "titles" ];
          };
        }
        {
          sensor = {
            name = "Cat TV Playback";
            unique_id = "cat_tv_playback";
            command = lib.escapeShellArgs [
              "${catTvPlaybackStatus}/bin/cat-tv-playback-status"
              "${pkgs.openssh}/bin/ssh"
              config.sops.secrets.cat-tv-status-key.path
              catTvKnownHosts
              hostMeta.catTv.host
            ];
            command_timeout = 10;
            scan_interval = 15;
            value_template = "{{ value_json.state }}";
            json_attributes = [ "app_id" ];
          };
        }
      ];
      template = [{
        sensor = [
          {
            name = "TV playback";
            unique_id = "cat_tv_status";
            icon = "mdi:youtube-tv";
            state = ''
              {%- set tv = states('media_player.lg_webos_tv_50uk6090pua') -%}
              {%- set source = state_attr('media_player.lg_webos_tv_50uk6090pua', 'source') -%}
              {%- if tv == 'off' -%}
                TV off
              {%- elif tv in ['unavailable', 'unknown'] -%}
                TV unavailable
              {%- elif is_state('script.cat_tv_control', 'on') -%}
                Starting video
              {%- elif source == 'YouTube AdFree' -%}
                {%- set playback = states('sensor.cat_tv_playback') -%}
                {%- if playback in ['playing', 'paused', 'starting'] -%}
                  {{- playback | title -}}
                {%- elif playback in ['idle', 'stopped'] -%}
                  YouTube open · {{ playback }}
                {%- else -%}
                  YouTube open · status unavailable
                {%- endif -%}
              {%- else -%}
                TV on · {{ source or 'source unknown' }}
              {%- endif -%}
            '';
          }
          {
            name = "Cat TV last requested";
            unique_id = "cat_tv_last_requested";
            icon = "mdi:video-outline";
            state = ''
              {%- set id = states('input_text.cat_tv_current_video') -%}
              {%- set titles = state_attr('sensor.cat_tv_discovery', 'titles') or {} -%}
              {{- (titles.get(id, id) if id | regex_match('^[A-Za-z0-9_-]{11}$') else 'None') | truncate(200) -}}
            '';
          }
        ];
      }];
      input_text.household_notify_actions = {
        name = "Household mobile notification actions";
        icon = "mdi:cellphone-message";
        max = 255;
      };
      input_text.cat_tv_current_video = {
        name = "Cat TV current video";
        icon = "mdi:cat";
        max = 11;
      };
      timer.house_timer = {
        name = "House Timer";
        duration = "00:10:00";
      };
      script = {
        youtube_preset = {
          alias = "Play YouTube preset";
          icon = "mdi:youtube-tv";
          mode = "restart";
          fields.video_id = {
            name = "YouTube video ID";
            required = true;
            selector.text = {};
          };
          sequence = [
            {
              action = "media_player.turn_on";
              target.entity_id = "media_player.lg_webos_tv_50uk6090pua";
            }
            {
              wait_template = "{{ states('media_player.lg_webos_tv_50uk6090pua') not in ['off', 'unavailable', 'unknown'] }}";
              timeout = "00:00:30";
              continue_on_timeout = false;
            }
            {
              action = "webostv.command";
              target.entity_id = "media_player.lg_webos_tv_50uk6090pua";
              data = {
                command = "system.launcher/launch";
                payload = {
                  id = "youtube.leanback.v4";
                  contentId = "{{ video_id }}";
                };
              };
            }
          ];
        };
        cat_tv = {
          alias = "Cat TV Play";
          icon = "mdi:cat";
          mode = "restart";
          sequence = [{ action = "script.cat_tv_control"; data.action_choice = "play"; }];
        };
        cat_tv_next = {
          alias = "Cat TV Next";
          icon = "mdi:skip-next";
          mode = "restart";
          sequence = [{ action = "script.cat_tv_control"; data.action_choice = "next"; }];
        };
        cat_tv_shuffle = {
          alias = "Cat TV Shuffle";
          icon = "mdi:shuffle";
          mode = "restart";
          sequence = [{ action = "script.cat_tv_control"; data.action_choice = "shuffle"; }];
        };
        cat_tv_control = {
          alias = "Cat TV control";
          mode = "restart";
          sequence = [
            {
              choose = [{
                conditions = "{{ action_choice == 'play' }}";
                sequence = [{
                  action = "homeassistant.update_entity";
                  target.entity_id = "sensor.cat_tv_discovery";
                  continue_on_error = true;
                }];
              }];
            }
            { variables.queue = catTvQueueTemplate; }
            {
              variables.video_id = ''
                {%- set options = queue.split(',') -%}
                {%- set current = states('input_text.cat_tv_current_video') -%}
                {%- if action_choice == 'play' -%}
                  {%- set latest = states('sensor.cat_tv_discovery') -%}
                  {{- latest if latest | regex_match('^[A-Za-z0-9_-]{11}$') else options[0] -}}
                {%- elif action_choice == 'next' -%}
                  {{- options[(options.index(current) + 1) % (options | count)] if current in options else options[0] -}}
                {%- else -%}
                  {%- set other = options | reject('equalto', current) | list -%}
                  {{- (other if other else options) | random -}}
                {%- endif -%}
              '';
            }
            {
              action = "input_text.set_value";
              target.entity_id = "input_text.cat_tv_current_video";
              data.value = "{{ video_id }}";
            }
            {
              action = "script.youtube_preset";
              data.video_id = "{{ video_id }}";
            }
            { delay = "00:00:20"; }
          ];
        };
        household_alert = {
          alias = "Send household alert";
          mode = "parallel";
          max = 10;
          fields = {
            title.name = "Title";
            message.name = "Message";
            url.name = "Open URL";
            tag.name = "Notification tag";
          };
          sequence = [
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ states('input_text.household_notify_actions') in ['', 'unknown', 'unavailable'] }}";
                }
              ];
              "then" = [
                {
                  action = "persistent_notification.create";
                  data = {
                    title = "{{ title }}";
                    message = "{{ message }}";
                    notification_id = "{{ tag }}";
                  };
                }
              ];
            }
            {
              repeat = {
                for_each = "{{ states('input_text.household_notify_actions').split(',') }}";
                sequence = [
                  {
                    "if" = [
                      {
                        condition = "template";
                        value_template = "{{ (repeat.item | trim).startswith('notify.mobile_app_') }}";
                      }
                    ];
                    "then" = [
                      {
                        action = "{{ repeat.item | trim }}";
                        data = {
                          title = "{{ title }}";
                          message = "{{ message }}";
                          data = {
                            url = "{{ url }}";
                            clickAction = "{{ url }}";
                            tag = "{{ tag }}";
                            group = "household-alerts";
                          };
                        };
                      }
                    ];
                  }
                ];
              };
            }
          ];
        };
        start_house_timer = {
          alias = "Start house timer";
          mode = "restart";
          sequence = [
            {
              service = "timer.start";
              target.entity_id = "timer.house_timer";
              data.duration = "00:10:00";
            }
          ];
        };
        stop_house_timer = {
          alias = "Stop house timer";
          mode = "restart";
          sequence = [
            {
              service = "timer.cancel";
              target.entity_id = "timer.house_timer";
            }
          ];
        };
        pause_house_timer = {
          alias = "Pause house timer";
          mode = "restart";
          sequence = [
            {
              service = "timer.pause";
              target.entity_id = "timer.house_timer";
            }
          ];
        };
        resume_house_timer = {
          alias = "Resume house timer";
          mode = "restart";
          sequence = [
            {
              service = "timer.start";
              target.entity_id = "timer.house_timer";
            }
          ];
        };
      };
    };
  };

  systemd.services.home-assistant.preStart = lib.mkAfter ''
    ln -sfn ${config.sops.secrets.household-automations.path} /var/lib/hass/household-automations.yaml
    ln -sfn ${config.sops.secrets.household-status.path} /var/lib/hass/household-status.yaml
    if [ ! -e /var/lib/hass/automations.yaml ] && [ ! -L /var/lib/hass/automations.yaml ]; then
      printf '[]\n' > /var/lib/hass/automations.yaml
    fi
    ${pkgs.python314}/bin/python3 ${../../assets/homeassistant/sync-local-passwords.py} \
      ${config.services.home-assistant.package}/bin/.hass-wrapped \
      ${config.sops.secrets.home-assistant-primary-password.path} \
      ${config.sops.secrets.home-assistant-secondary-password.path}
  '';

  services.wyoming.faster-whisper.servers.house = {
    enable = true;
    uri = "tcp://127.0.0.1:10300";
    model = "tiny-int8";
    language = "en";
  };

  services.wyoming.piper.servers.house = {
    enable = true;
    uri = "tcp://127.0.0.1:10200";
    voice = piperVoice;
  };

  services.wyoming.openwakeword = {
    enable = true;
    uri = "tcp://127.0.0.1:10400";
    customModelsDirectories = [ "/var/lib/wyoming/openwakeword/custom" ];
    threshold = 0.5;
    triggerLevel = 1;
  };

  services.wyoming.satellite = {
    enable = true;
    user = "wyoming";
    group = "wyoming";
    uri = "tcp://127.0.0.1:10700";
    name = "House USB Mic";
    area = "Office";
    microphone.command = "arecord -D default -r 16000 -c 1 -f S16_LE -t raw";
    sound.command = "aplay -D default -r 22050 -c 1 -f S16_LE -t raw";
    extraArgs = [
      "--wake-uri"
      "tcp://127.0.0.1:10400"
      "--wake-word-name"
      "hey_rudy"
    ];
  };
  users.users.wyoming = {
    isSystemUser = true;
    group = "wyoming";
    extraGroups = [ "audio" ];
  };
  users.groups.wyoming = {};
  systemd.services.wyoming-satellite = {
    unitConfig.ConditionPathExistsGlob = "/dev/snd/pcmC*D*c";
    serviceConfig = {
      PrivateDevices = lib.mkForce false;
      DevicePolicy = lib.mkForce "auto";
      DeviceAllow = lib.mkForce [ "/dev/snd/* rw" ];
    };
  };
  systemd.paths.wyoming-satellite-usb-audio = {
    description = "Start Wyoming satellite when a USB audio capture device appears";
    wantedBy = [ "multi-user.target" ];
    pathConfig = {
      PathExistsGlob = "/dev/snd/pcmC*D*c";
      Unit = "wyoming-satellite.service";
    };
  };

  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";
  virtualisation.oci-containers.containers.flaresolverr = {
    image = "ghcr.io/flaresolverr/flaresolverr:v3.5.2@sha256:c80ae007ce2ccdcd217a12426e4f039ef763ff90738c808d38810c3e59323767";
    ports = [ "127.0.0.1:8191:8191" ];
    volumes = [ "/var/lib/flaresolverr:/config" ];
    environment = {
      LOG_LEVEL = "info";
      LOG_FILE = "none";
      LOG_HTML = "false";
      CAPTCHA_SOLVER = "none";
      TZ = config.time.timeZone;
    };
  };
  virtualisation.oci-containers.containers.dashy = {
    image = "docker.io/lissy93/dashy:4.0.0";
    cmd = [
      "sh"
      "-lc"
      ''
        node <<'JS' || exit 1
        const fs = require("fs");
        const path = "/app/services/status-check.js";
        let content = fs.readFileSync(path, "utf8");
        function patch(before, after) {
          if (content.includes(after)) return;
          if (!content.includes(before)) throw new Error("Unsupported Dashy status-check.js");
          content = content.replace(before, after);
        }
        patch(
          "module.exports = (paramStr, render) => {\n",
          'module.exports = (paramStr, render) => {\n  paramStr = paramStr && paramStr.replace(/^\\/\\?/, "?");\n',
        );
        // Dashy also accepts 2xx and some 3xx responses when acceptCodes is set.
        patch(
          "  const startTime = new Date();",
          '  const isGrafanaHealth = url === "${grafanaHealthUrl}";\n  const startTime = new Date();',
        );
        patch(
          "    maxRedirects,\n",
          "    maxRedirects: isGrafanaHealth ? 0 : maxRedirects,\n",
        );
        patch(
          "      const successStatus = getResponseType(statusCode, validCodes);",
          "      const successStatus = isGrafanaHealth ? statusCode === 200 : getResponseType(statusCode, validCodes);",
        );
        fs.writeFileSync(path, content);
        JS
        exec node server.js
      ''
    ];
    extraOptions = [ "--network=host" ];
    volumes = [
      "${dashyConfig}:/app/user-data/conf.yml:ro"
      "/etc/localtime:/etc/localtime:ro"
    ];
    environment = {
      NODE_ENV = "production";
      PORT = "8082";
      TZ = config.time.timeZone;
    };
  };
  virtualisation.oci-containers.containers.frigate = {
    image = "ghcr.io/blakeblackshear/frigate:0.18.4@sha256:8fb6d291e58e6ace8bf597a88090b54a4227f01f52573f3c7aec421e3de9821b";
    environmentFiles = [ config.sops.templates."frigate.env".path ];
    ports = [ "127.0.0.1:8971:8971" "127.0.0.1:8554:8554" ];
    volumes = [
      "/var/lib/frigate/config:/config"
      "/srv/storage/external/cameras/frigate:/media/frigate"
      "/etc/localtime:/etc/localtime:ro"
    ];
    environment.TZ = config.time.timeZone;
    extraOptions = [
      "--network=podman"
      "--ip=${frigateContainerIp}"
      "--shm-size=512m"
      "--tmpfs=/tmp/cache:rw,size=1g"
      "--security-opt=no-new-privileges"
    ];
  };
  systemd.services.podman-frigate = {
    after = [ "srv-storage-external.mount" ];
    requires = [ "srv-storage-external.mount" ];
    serviceConfig.ExecStartPre = lib.mkBefore [
      "${frigatePrepare}/bin/frigate-prepare"
    ];
  };
  virtualisation.oci-containers.containers.open-webui = {
    image = openWebuiImage;
    cmd = lib.optionals gmailEnabled [ "python3" "/open-webui-gmail.py" ];
    dependsOn = [];
    environmentFiles = [ config.sops.templates."open-webui.env".path ];
    environment = {
      HOST = "127.0.0.1";
      PORT = "8083";
      WEBUI_URL = "https://ai.${domain}";
      WEBUI_NAME = "Homelab AI";
      WEBUI_BANNERS = builtins.toJSON [
        {
          id = "ai-cost-notice";
          type = "info";
          title = "Usage and privacy";
          content = "Prompts, conversation context, attachments, search queries, and retrieved public content may be sent to OpenAI. Reasoning tokens and retrieved web content are billed. OpenAI's project dashboard is the authoritative dollar total."
            + lib.optionalString gmailEnabled " When you connect Gmail, Homelab AI can search and read your mail in chat. Relevant excerpts may be sent to OpenAI and saved in chat history.";
          dismissible = true;
          timestamp = 0;
        }
      ];
      WEBUI_AUTH = "true";
      WEBUI_AUTH_TRUSTED_EMAIL_HEADER = "Remote-Email";
      WEBUI_AUTH_TRUSTED_NAME_HEADER = "Remote-Name";
      WEBUI_AUTH_TRUSTED_ROLE_HEADER = "X-OpenWebUI-Role";
      ENABLE_SIGNUP = "false";
      ENABLE_LOGIN_FORM = "false";
      DEFAULT_USER_ROLE = "user";
      ENABLE_PERSISTENT_CONFIG = "false";
      ENABLE_OLLAMA_API = "false";
      ENABLE_OPENAI_API = "true";
      OPENAI_API_BASE_URL = "http://${local.aiGateway}/v1";
      OPENAI_API_KEY = "policy-gateway";
      OPENAI_API_CONFIGS = builtins.toJSON {
        "0" = {
          enable = true;
          api_type = "responses";
          connection_type = "external";
          model_ids = [];
        };
      };
      DEFAULT_MODELS = "economy";
      ENABLE_WEB_SEARCH = "false";
      ENABLE_IMAGE_GENERATION = "false";
      ENABLE_CODE_EXECUTION = "false";
      ENABLE_CODE_INTERPRETER = "false";
      ENABLE_API_KEYS = "false";
      ENABLE_TOOLS = "false";
      ENABLE_FUNCTIONS = "false";
      ENABLE_TOOL_SERVERS = lib.boolToString gmailEnabled;
      ENABLE_AUTOMATIONS = "false";
      CHAT_RESPONSE_MAX_TOOL_CALL_ITERATIONS = "8";
      ENABLE_OPENAI_API_PASSTHROUGH = "false";
      BYPASS_MODEL_ACCESS_CONTROL = "true";
      ENABLE_EVALUATION_ARENA_MODELS = "false";
      ENABLE_COMMUNITY_SHARING = "false";
      ENABLE_ADMIN_CHAT_ACCESS = "false";
      ENABLE_ADMIN_EXPORT = "false";
      ENABLE_ADMIN_ANALYTICS = "true";
      USER_PERMISSIONS_WORKSPACE_MODELS_ACCESS = "false";
      USER_PERMISSIONS_WORKSPACE_KNOWLEDGE_ACCESS = "false";
      USER_PERMISSIONS_WORKSPACE_TOOLS_ACCESS = "false";
      USER_PERMISSIONS_WORKSPACE_PROMPTS_ACCESS = "false";
      USER_PERMISSIONS_FEATURES_API_KEYS = "false";
      USER_PERMISSIONS_FEATURES_WEB_SEARCH = "false";
      USER_PERMISSIONS_FEATURES_IMAGE_GENERATION = "false";
      USER_PERMISSIONS_FEATURES_CODE_INTERPRETER = "false";
      ENABLE_RESPONSES_API_STATEFUL = "false";
      RAG_EMBEDDING_ENGINE = "openai";
      BYPASS_EMBEDDING_AND_RETRIEVAL = "true";
      AUDIO_STT_ENGINE = "";
      AUDIO_TTS_ENGINE = "";
    };
    extraOptions = [
      "--network=host"
      "--cpus=1"
      "--memory=1g"
      "--memory-swap=1g"
      "--pids-limit=512"
      "--cap-drop=all"
      "--security-opt=no-new-privileges"
    ];
    volumes = [
      "/var/lib/open-webui:/app/backend/data"
      "/etc/localtime:/etc/localtime:ro"
    ] ++ lib.optionals gmailEnabled [
      "${../../modules/open-webui-gmail.py}:/open-webui-gmail.py:ro"
    ];
  };
  systemd.services.podman-open-webui = {
    after = [ "openai-policy-gateway.service" ];
    requires = [ "openai-policy-gateway.service" ];
  };

  users.groups.grafana-proxy = {};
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

  systemd.services.netflow-collector = {
    description = "NetFlow collector for OPNsense";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      DynamicUser = true;
      StateDirectory = "netflow";
      StateDirectoryMode = "0700";
      ExecStartPre = "${lib.getExe' pkgs.nfdump "nfexpire"} -u ${netflowDirectory} -s 1G -t 7d -w 95";
      ExecStart = "${lib.getExe' pkgs.nfdump "nfcapd"} -b ${hostMeta.ip} -p ${toString netflowPort} -w ${netflowDirectory} -t 60 -e";
      Restart = "on-failure";
    };
  };

  services.loki = {
    enable = true;
    configuration = {
      auth_enabled = false;
      server = {
        http_listen_address = "127.0.0.1";
        http_listen_port = 3100;
        grpc_listen_port = 0;
      };
      common = {
        path_prefix = "/var/lib/loki";
        storage.filesystem = {
          chunks_directory = "/var/lib/loki/chunks";
          rules_directory = "/var/lib/loki/rules";
        };
        replication_factor = 1;
        ring.kvstore.store = "inmemory";
      };
      schema_config.configs = [
        {
          from = "2024-01-01";
          store = "tsdb";
          object_store = "filesystem";
          schema = "v13";
          index = {
            prefix = "index_";
            period = "24h";
          };
        }
      ];
      limits_config = {
        retention_period = "168h";
        allow_structured_metadata = true;
      };
      compactor = {
        working_directory = "/var/lib/loki/compactor";
        retention_enabled = true;
        delete_request_store = "filesystem";
      };
    };
  };

  services.alloy = {
    enable = true;
    extraFlags = [
      "--server.http.listen-addr=127.0.0.1:12345"
      "--disable-reporting"
    ];
  };

  environment.etc."alloy/config.alloy".text = ''
    discovery.relabel "journal" {
      targets = []

      rule {
        source_labels = ["__journal__systemd_unit"]
        target_label  = "unit"
      }

      rule {
        source_labels = ["__journal_syslog_identifier"]
        target_label  = "syslog_identifier"
      }

      rule {
        source_labels = ["__journal_priority_keyword"]
        target_label  = "level"
      }
    }

    loki.source.journal "system" {
      max_age       = "12h"
      relabel_rules = discovery.relabel.journal.rules
      labels        = {
        job  = "systemd-journal",
        host = "core",
      }
      forward_to    = [loki.write.local.receiver]
    }

    discovery.relabel "opnsense" {
      targets = []

      rule {
        source_labels = ["__syslog_message_app_name"]
        target_label  = "syslog_identifier"
      }

      rule {
        source_labels = ["__syslog_message_severity"]
        target_label  = "level"
      }
    }

    loki.source.syslog "opnsense" {
      listener {
        address                = "${hostMeta.ip}:${toString syslogPort}"
        protocol               = "tcp"
        syslog_format          = "rfc5424"
        use_incoming_timestamp = true
        labels = {
          job  = "opnsense",
          host = "opnsense",
        }
      }

      relabel_rules = discovery.relabel.opnsense.rules
      forward_to    = [loki.write.local.receiver]
    }

    loki.write "local" {
      endpoint {
        url = "http://${local.loki}/loki/api/v1/push"
      }
    }
  '';

  systemd.services.grafana.serviceConfig = {
    SupplementaryGroups = [ "grafana-proxy" ];
    # Create the setgid directory outside Grafana's RestrictSUIDSGID sandbox.
    ExecStartPre = [
      "+${lib.getExe' pkgs.systemd "systemd-tmpfiles"} --create ${pkgs.writeText "grafana-proxy.conf" ''
        d ${grafanaProxyDirectory} 2750 grafana grafana-proxy -
      ''}"
    ];
  };

  services.grafana = {
    enable = true;
    settings = {
      security.secret_key = "$__file{${config.sops.secrets.grafana-secret-key.path}}";
      server = {
        protocol = "socket";
        socket = grafanaSocket;
        socket_mode = "0660";
        domain = "grafana.${domain}";
        root_url = "${externalScheme}://grafana.${domain}";
      };
      auth = {
        disable_login_form = true;
        disable_signout_menu = true;
      };
      "auth.proxy" = {
        enabled = true;
        header_name = "Remote-User";
        header_property = "username";
        auto_sign_up = true;
        whitelist = "";
        headers = "Name:Remote-Name Email:Remote-Email Groups:Remote-Groups";
      };
      users = {
        allow_sign_up = false;
        auto_assign_org_role = "Admin";
      };
      analytics.reporting_enabled = false;
    };
    provision = {
      enable = true;
      datasources.settings.datasources = [
        {
          name = "Prometheus";
          uid = "prometheus";
          type = "prometheus";
          access = "proxy";
          url = "http://${local.prometheus}";
          isDefault = true;
        }
        {
          name = "Loki";
          uid = "loki";
          type = "loki";
          access = "proxy";
          url = "http://${local.loki}";
          jsonData = {
            maxLines = 1000;
          };
        }
      ];
      dashboards.settings.providers = [
        {
          name = "Homelab";
          type = "file";
          disableDeletion = false;
          editable = true;
          options.path = dashboardDir;
        }
      ];
    };
  };

  services.prometheus = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = 9090;
    exporters.blackbox = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = 9115;
      openFirewall = false;
      configFile = pkgs.writeText "blackbox.yml" (builtins.toJSON {
        modules = networkMonitoring.probeModules // {
          http_2xx = {
            prober = "http";
            timeout = "5s";
            http = { preferred_ip_protocol = "ip4"; follow_redirects = true; };
          };
        };
      });
    };
    exporters.snmp = lib.mkIf networkMonitoring.snmp.enable {
      enable = true;
      listenAddress = "127.0.0.1";
      openFirewall = false;
      configuration = networkMonitoring.snmp.configuration;
      environmentFile = config.sops.secrets.network-snmp-exporter-env.path;
    };
    globalConfig.scrape_interval = "30s";
    scrapeConfigs = [
      {
        job_name = "prometheus";
        static_configs = [{ targets = [ local.prometheus ]; }];
      }
      {
        job_name = "node";
        static_configs = [{
          targets = [ "127.0.0.1:9100" ];
          labels.host = "core";
        }];
      }
      {
        job_name = "blackbox";
        metrics_path = "/probe";
        params.module = [ "http_2xx" ];
        static_configs = [
          { targets = [ "https://grafana.${domain}" ]; labels = { service = "grafana"; tier = "admin"; }; }
          { targets = [ "https://logs.${domain}" ]; labels = { service = "logs"; tier = "admin"; }; }
          { targets = [ "https://prometheus.${domain}" ]; labels = { service = "prometheus"; tier = "admin"; }; }
          { targets = [ "https://alerts.${domain}" ]; labels = { service = "alertmanager"; tier = "admin"; }; }
          { targets = [ "https://house.${domain}" ]; labels = { service = "home-assistant"; tier = "home"; }; }
          { targets = [ "http://${local.frigate}/" ]; labels = { service = "frigate"; tier = "home"; }; }
          { targets = [ "https://watch.${domain}" ]; labels = { service = "jellyfin"; tier = "media"; }; }
          { targets = [ "https://movies.${domain}" ]; labels = { service = "radarr"; tier = "media"; }; }
          { targets = [ "https://tv.${domain}" ]; labels = { service = "sonarr"; tier = "media"; }; }
          { targets = [ "https://indexers.${domain}" ]; labels = { service = "prowlarr"; tier = "media"; }; }
          { targets = [ "https://subtitles.${domain}" ]; labels = { service = "bazarr"; tier = "media"; }; }
          { targets = [ "https://torrents.${domain}" ]; labels = { service = "qbittorrent"; tier = "downloads"; }; }
        ];
        relabel_configs = [
          {
            source_labels = [ "__address__" ];
            target_label = "__param_target";
          }
          {
            source_labels = [ "__param_target" ];
            target_label = "instance";
          }
          {
            target_label = "__address__";
            replacement = local.blackbox;
          }
        ];
      }
    ] ++ networkMonitoring.scrapeConfigs;
    alertmanagers = [
      {
        scheme = "http";
        static_configs = [{ targets = [ local.alertmanager ]; }];
      }
    ];
    rules = [
      ''
        groups:
          - name: homelab
            rules:
              - alert: NodeExporterDown
                expr: up{job="node"} == 0
                for: 5m
                labels:
                  severity: critical
                annotations:
                  summary: "Node exporter is down on {{ $labels.host }}"
              - alert: ServiceEndpointDown
                expr: probe_success{job="blackbox"} == 0
                for: 5m
                labels:
                  severity: critical
                annotations:
                  summary: "{{ $labels.service }} endpoint is not reachable"
              - alert: ServiceHttpSlow
                expr: probe_http_duration_seconds{job="blackbox",phase="processing"} > 2
                for: 10m
                labels:
                  severity: warning
                annotations:
                  summary: "{{ $labels.service }} HTTP processing is slower than 2 seconds"
              - alert: TlsCertExpiringSoon
                expr: probe_ssl_earliest_cert_expiry{job="blackbox"} - time() < 14 * 24 * 60 * 60
                for: 1h
                labels:
                  severity: warning
                annotations:
                  summary: "{{ $labels.service }} TLS certificate expires within 14 days"
              - alert: SystemdUnitFailed
                expr: node_systemd_unit_state{job="node",host="core",state="failed"} == 1
                for: 5m
                labels:
                  severity: warning
                annotations:
                  summary: "{{ $labels.name }} is failed on {{ $labels.host }}"
              - alert: FilesystemNearlyFull
                expr: 100 * (1 - (node_filesystem_avail_bytes{job="node",mountpoint=~"/|/srv/media|/srv/downloads|/srv/storage/external",fstype!="rootfs"} / node_filesystem_size_bytes{job="node",mountpoint=~"/|/srv/media|/srv/downloads|/srv/storage/external",fstype!="rootfs"})) > 85
                for: 15m
                labels:
                  severity: warning
                annotations:
                  summary: "{{ $labels.mountpoint }} is over 85% used on {{ $labels.host }}"
              - alert: FilesystemCritical
                expr: 100 * (1 - (node_filesystem_avail_bytes{job="node",mountpoint=~"/|/srv/media|/srv/downloads|/srv/storage/external",fstype!="rootfs"} / node_filesystem_size_bytes{job="node",mountpoint=~"/|/srv/media|/srv/downloads|/srv/storage/external",fstype!="rootfs"})) > 95
                for: 5m
                labels:
                  severity: critical
                annotations:
                  summary: "{{ $labels.mountpoint }} is over 95% used on {{ $labels.host }}"
              - alert: FilesystemReadonly
                expr: node_filesystem_readonly{job="node",host="core",mountpoint=~"/|/srv/media|/srv/downloads|/srv/storage/external"} == 1
                for: 5m
                labels:
                  severity: critical
                annotations:
                  summary: "{{ $labels.mountpoint }} is read-only on {{ $labels.host }}"
              - alert: MediaMountMissing
                expr: absent(node_filesystem_size_bytes{job="node",host="core",mountpoint="/srv/media"})
                for: 2m
                labels:
                  severity: critical
                annotations:
                  summary: "/srv/media is not mounted from the external SSD"
              - alert: DownloadsMountMissing
                expr: absent(node_filesystem_size_bytes{job="node",host="core",mountpoint="/srv/downloads"})
                for: 2m
                labels:
                  severity: critical
                annotations:
                  summary: "/srv/downloads is not mounted from the external SSD"
              - alert: HighMemoryUsage
                expr: 100 * (1 - (node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes{job="node"})) > 90
                for: 15m
                labels:
                  severity: warning
                annotations:
                  summary: "Memory usage is over 90% on {{ $labels.host }}"
      ''
    ];
    ruleFiles = map (pkgs.writeText "network-alerts.yml") networkMonitoring.alertRules;
    alertmanager = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = 9093;
      configuration = {
        route = {
          receiver = "null";
          group_by = [ "alertname" "host" "service" ];
          routes = [
            {
              matchers = [ "severity=\"info\"" ];
              receiver = "null";
            }
            {
              matchers = [ "severity=\"critical\"" ];
              receiver = "slack";
              group_wait = "15s";
              group_interval = "5m";
              repeat_interval = "2h";
            }
            {
              matchers = [ "severity=\"warning\"" ];
              receiver = "slack";
              group_wait = "1m";
              group_interval = "15m";
              repeat_interval = "12h";
            }
          ];
        };
        receivers = [
          { name = "null"; }
          {
            name = "slack";
            slack_configs = [
              {
                api_url_file = config.sops.secrets.slack-webhook-url.path;
                channel = "#homelab-alerts";
                send_resolved = true;
                title = "{{ .Status | toUpper }} {{ .CommonLabels.alertname }}";
                text = ''
                  Severity: {{ .CommonLabels.severity }}
                  {{ range .Alerts -}}
                  {{ if .Labels.host }}Host: {{ .Labels.host }} {{ end }}{{ if .Labels.service }}Service: {{ .Labels.service }} {{ end }}{{ if .Labels.mountpoint }}Mount: {{ .Labels.mountpoint }} {{ end }}
                  {{ .Annotations.summary }}
                  {{ end }}
                '';
              }
            ];
          }
        ];
      };
    };
  };
  systemd.services.alertmanager.serviceConfig.SupplementaryGroups = [ "prometheus" ];

  services.jellyfin = {
    enable = true;
    package = pkgsJellyfin.jellyfin;
    openFirewall = false;
    group = "media";
  };
  systemd.services.jellyfin = {
    after = [ "lldap-provision.service" ];
    requires = [ "lldap-provision.service" ];
    unitConfig.RequiresMountsFor = [ "/srv/media" ];
    serviceConfig.ExecStartPre = [
      "+${jellyfinLdapSetup}/bin/jellyfin-ldap-setup"
      "+${jellyfinEnhancedSetup}/bin/jellyfin-enhanced-setup"
    ];
  };

  services.seerr = {
    enable = true;
    openFirewall = false;
  };

  systemd.services.radarr.preStart = ''
    cfg=/var/lib/radarr/.config/Radarr/config.xml
    if [ -f "$cfg" ]; then
      ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
        -u "/Config/AuthenticationMethod[1]" -v "External" \
        -d "/Config/AuthenticationMethod[position()>1]" \
        -u "/Config/AuthenticationRequired[1]" -v "DisabledForLocalAddresses" \
        -d "/Config/AuthenticationRequired[position()>1]" \
        "$cfg"
    fi
  '';
  systemd.services.sonarr.preStart = ''
    cfg=/var/lib/sonarr/.config/NzbDrone/config.xml
    if [ -f "$cfg" ]; then
      ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
        -u "/Config/AuthenticationMethod[1]" -v "External" \
        -d "/Config/AuthenticationMethod[position()>1]" \
        -u "/Config/AuthenticationRequired[1]" -v "DisabledForLocalAddresses" \
        -d "/Config/AuthenticationRequired[position()>1]" \
        "$cfg"
    fi
  '';

  services.radarr = { enable = true; group = "media"; openFirewall = false; };
  services.sonarr = { enable = true; group = "media"; openFirewall = false; };
  systemd.services.radarr.unitConfig.RequiresMountsFor = [ "/srv/media" "/srv/downloads" ];
  systemd.services.sonarr.unitConfig.RequiresMountsFor = [ "/srv/media" "/srv/downloads" ];
  systemd.services.radarr.serviceConfig.UMask = lib.mkForce "0002";
  systemd.services.sonarr.serviceConfig.UMask = lib.mkForce "0002";
  services.prowlarr = { enable = true; openFirewall = false; };

  systemd.services.prowlarr.preStart = ''
    cfg=/var/lib/prowlarr/config.xml
    if [ -f "$cfg" ]; then
      ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
        -u "/Config/AuthenticationMethod[1]" -v "External" \
        -d "/Config/AuthenticationMethod[position()>1]" \
        -u "/Config/AuthenticationRequired[1]" -v "DisabledForLocalAddresses" \
        -d "/Config/AuthenticationRequired[position()>1]" \
        "$cfg"
    fi
  '';

  systemd.services.media-stack-config = {
    description = "Configure media automation service integrations";
    after = [ "seerr.service" "radarr.service" "sonarr.service" "qbittorrent.service" "prowlarr.service" "podman-flaresolverr.service" ];
    wants = [ "seerr.service" "radarr.service" "sonarr.service" "qbittorrent.service" "prowlarr.service" "podman-flaresolverr.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -euo pipefail

      ${pkgs.python3}/bin/python3 <<'PY'
      import json
      import time
      import urllib.error
      import urllib.request
      import xml.etree.ElementTree as ET
      from pathlib import Path

      radarr_config = Path("/var/lib/radarr/.config/Radarr/config.xml")
      sonarr_config = Path("/var/lib/sonarr/.config/NzbDrone/config.xml")
      prowlarr_config = Path("/var/lib/prowlarr/config.xml")
      jellyseerr_settings = Path("/var/lib/private/jellyseerr/config/settings.json")
      radarr_base_url = "http://127.0.0.1:7878/api/v3"
      sonarr_base_url = "http://127.0.0.1:8989/api/v3"
      prowlarr_base_url = "http://127.0.0.1:9696/api/v1"
      seerr_base_url = "http://127.0.0.1:5055/api/v1"

      interactive_search = {
          "enableRss": False,
          "enableAutomaticSearch": False,
          "enableInteractiveSearch": True,
      }

      def read_api_key(path):
          if not path.exists():
              return ""
          return ET.parse(path).getroot().findtext("ApiKey", default="")

      def api(base_url, method, path, api_key, payload=None):
          data = None
          headers = {"X-Api-Key": api_key}
          if payload is not None:
              data = json.dumps(payload).encode("utf-8")
              headers["Content-Type"] = "application/json"
          req = urllib.request.Request(
              f"{base_url}/{path}",
              data=data,
              headers=headers,
              method=method,
          )
          with urllib.request.urlopen(req, timeout=10) as response:
              body = response.read()
          return json.loads(body.decode("utf-8")) if body else None

      def wait_for_radarr(api_key):
          for _ in range(60):
              try:
                  api("http://127.0.0.1:7878/api/v3", "GET", "system/status", api_key)
                  return
              except (OSError, urllib.error.URLError):
                  time.sleep(1)
          raise RuntimeError("Timed out waiting for Radarr API")

      def wait_for_sonarr(api_key):
          for _ in range(60):
              try:
                  api("http://127.0.0.1:8989/api/v3", "GET", "system/status", api_key)
                  return
              except (OSError, urllib.error.URLError):
                  time.sleep(1)
          raise RuntimeError("Timed out waiting for Sonarr API")

      def wait_for_prowlarr(api_key):
          for _ in range(60):
              try:
                  api("http://127.0.0.1:9696/api/v1", "GET", "system/status", api_key)
                  return
              except (OSError, urllib.error.URLError):
                  time.sleep(1)
          raise RuntimeError("Timed out waiting for Prowlarr API")

      def wait_for_flaresolverr():
          payload = {
              "cmd": "sessions.list",
          }
          for _ in range(60):
              try:
                  req = urllib.request.Request(
                      "http://127.0.0.1:8191/v1",
                      data=json.dumps(payload).encode("utf-8"),
                      headers={"Content-Type": "application/json"},
                      method="POST",
                  )
                  with urllib.request.urlopen(req, timeout=70) as response:
                      if response.status == 200:
                          return
              except (OSError, urllib.error.URLError):
                  time.sleep(1)
          raise RuntimeError("Timed out waiting for FlareSolverr API")

      def ensure_tag(base_url, api_key, label):
          tags = api(base_url, "GET", "tag", api_key)
          for tag in tags:
              if tag.get("label") == label:
                  return tag["id"]
          tag = api(base_url, "POST", "tag", api_key, {"label": label})
          return tag["id"]

      def set_field(fields, name, value):
          for field in fields:
              if field.get("name") == name:
                  field["value"] = value
                  return
          fields.append({"name": name, "value": value})

      def save_named(base_url, api_key, endpoint, resources, desired):
          current = next((item for item in resources if item["name"] == desired["name"]), None)
          if current is None:
              return api(base_url, "POST", endpoint, api_key, desired)
          if any(current.get(key) != value for key, value in desired.items()):
              return api(base_url, "PUT", f"{endpoint}/{current['id']}", api_key,
                         {**current, **desired})
          return current

      def ensure_quality_profile(base_url, api_key, name, qualities, format_scores=None):
          format_scores = format_scores or {}
          schema = api(base_url, "GET", "qualityprofile/schema", api_key)
          # Flatten the default Web groups so each source can be ordered explicitly.
          items = [item for entry in schema["items"] for item in (entry["items"] or [entry])]
          by_quality = {item["quality"]["name"]: item["quality"] for item in items}
          selected = set(qualities)
          ordered = [quality for quality in by_quality if quality not in selected] + qualities
          minimum_score = sum(format_scores.values())
          profile = {
              "name": name,
              "upgradeAllowed": False,
              "cutoff": by_quality[qualities[-1]]["id"],
              "items": [
                  {"quality": by_quality[quality], "items": [], "allowed": quality in selected}
                  for quality in ordered
              ],
              "minFormatScore": minimum_score,
              "cutoffFormatScore": minimum_score,
              "minUpgradeFormatScore": 1,
              "formatItems": [
                  {**item, "score": format_scores.get(item["format"], 0)}
                  for item in schema["formatItems"]
              ],
          }
          if "language" in schema:
              profile["language"] = {"id": -1, "name": "Any"}
          profiles = api(base_url, "GET", "qualityprofile", api_key)
          return save_named(base_url, api_key, "qualityprofile", profiles, profile)

      def ensure_season_pack_format(api_key):
          name = "Household Season Pack"
          formats = api(sonarr_base_url, "GET", "customformat", api_key)
          spec = {
              "name": "Season Pack",
              "implementation": "ReleaseTypeSpecification",
              "negate": False,
              "required": True,
              # Value 3 is Sonarr's Season Pack release type.
              "fields": [{"name": "value", "value": 3}],
          }
          desired = {"name": name, "includeCustomFormatWhenRenaming": False, "specifications": [spec]}
          current = next((item for item in formats if item["name"] == name), None)
          if current is None:
              result = api(sonarr_base_url, "POST", "customformat", api_key, desired)
              return result["id"]
          endpoint = f"customformat/{current['id']}"
          result = api(sonarr_base_url, "GET", endpoint, api_key)
          saved_specs = [
              {
                  **{key: saved[key] for key in spec if key != "fields"},
                  "fields": [{"name": field["name"], "value": field["value"]} for field in saved["fields"]],
              }
              for saved in result["specifications"]
          ]
          if result["includeCustomFormatWhenRenaming"] or saved_specs != [spec]:
              api(sonarr_base_url, "PUT", endpoint, api_key, {**desired, "id": current["id"]})
          return result["id"]

      def ensure_root_folder(base_url, api_key, path):
          folders = api(base_url, "GET", "rootfolder", api_key)
          if not any(folder["path"].rstrip("/") == path for folder in folders):
              api(base_url, "POST", "rootfolder", api_key, {"path": path})

      def disable_indexer_automation(base_url, api_key):
          for indexer in api(base_url, "GET", "indexer", api_key):
              if indexer["enableRss"] or indexer["enableAutomaticSearch"]:
                  api(base_url, "PUT", f"indexer/{indexer['id']}?forceSave=true", api_key,
                      {**indexer, **interactive_search})

      def ensure_seerr_server(api_key, service, port, root, profile, external_url, options):
          endpoint = f"settings/{service}"
          servers = api(seerr_base_url, "GET", endpoint, api_key)
          standard_servers = [server for server in servers if not server.get("is4k")]
          current = next((server for server in standard_servers if server["port"] == port), None)
          if current is None:
              current = next((server for server in standard_servers if server.get("isDefault")), None)
          desired = {
              "name": service.capitalize(),
              **(current or {}),
              **options,
              "hostname": "127.0.0.1",
              "port": port,
              "useSsl": False,
              "baseUrl": "",
              "activeProfileId": profile["id"],
              "activeProfileName": profile["name"],
              "activeDirectory": root,
              "isDefault": True,
              "is4k": False,
              "externalUrl": external_url,
              "syncEnabled": True,
              "preventSearch": True,
          }
          if current is None:
              api(seerr_base_url, "POST", endpoint, api_key, desired)
          elif desired != current:
              desired.pop("id")
              api(seerr_base_url, "PUT", f"{endpoint}/{current['id']}", api_key, desired)

      radarr_api_key = read_api_key(radarr_config)
      sonarr_api_key = read_api_key(sonarr_config)
      prowlarr_api_key = read_api_key(prowlarr_config)
      if not radarr_api_key:
          raise RuntimeError("Radarr API key is empty")
      if not sonarr_api_key:
          raise RuntimeError("Sonarr API key is empty")
      wait_for_radarr(radarr_api_key)
      wait_for_sonarr(sonarr_api_key)

      if not prowlarr_api_key:
          raise RuntimeError("Prowlarr API key is empty")
      wait_for_prowlarr(prowlarr_api_key)
      # This Prowlarr instance serves the household media apps. Keep existing
      # profile assignments and seed thresholds, including the default profile.
      sync_profiles_changed = False
      for profile in api(prowlarr_base_url, "GET", "appProfile", prowlarr_api_key):
          if any(profile.get(key) != value for key, value in interactive_search.items()):
              api(prowlarr_base_url, "PUT", f"appProfile/{profile['id']}", prowlarr_api_key,
                  {**profile, **interactive_search})
              sync_profiles_changed = True
      disable_indexer_automation(radarr_base_url, radarr_api_key)
      disable_indexer_automation(sonarr_base_url, sonarr_api_key)

      radarr_download_clients = api("http://127.0.0.1:7878/api/v3", "GET", "downloadclient", radarr_api_key)
      if not any(client.get("implementation") == "QBittorrent" for client in radarr_download_clients):
          api("http://127.0.0.1:7878/api/v3", "POST", "downloadclient", radarr_api_key, {
              "enable": True,
              "protocol": "torrent",
              "priority": 1,
              "removeCompletedDownloads": True,
              "removeFailedDownloads": True,
              "name": "qBittorrent",
              "fields": [
                  {"name": "host", "value": "127.0.0.1"},
                  {"name": "port", "value": 8080},
                  {"name": "useSsl", "value": False},
                  {"name": "urlBase", "value": ""},
                  {"name": "username", "value": ""},
                  {"name": "password", "value": ""},
                  {"name": "movieCategory", "value": "radarr"},
                  {"name": "movieImportedCategory", "value": ""},
                  {"name": "recentMoviePriority", "value": 0},
                  {"name": "olderMoviePriority", "value": 0},
                  {"name": "initialState", "value": 0},
                  {"name": "sequentialOrder", "value": False},
                  {"name": "firstAndLast", "value": False},
                  {"name": "contentLayout", "value": 0},
              ],
              "implementationName": "qBittorrent",
              "implementation": "QBittorrent",
              "configContract": "QBittorrentSettings",
              "tags": [],
          })

      sonarr_download_clients = api("http://127.0.0.1:8989/api/v3", "GET", "downloadclient", sonarr_api_key)
      if not any(client.get("implementation") == "QBittorrent" for client in sonarr_download_clients):
          api("http://127.0.0.1:8989/api/v3", "POST", "downloadclient", sonarr_api_key, {
              "enable": True,
              "protocol": "torrent",
              "priority": 1,
              "removeCompletedDownloads": True,
              "removeFailedDownloads": True,
              "name": "qBittorrent",
              "fields": [
                  {"name": "host", "value": "127.0.0.1"},
                  {"name": "port", "value": 8080},
                  {"name": "useSsl", "value": False},
                  {"name": "urlBase", "value": ""},
                  {"name": "username", "value": ""},
                  {"name": "password", "value": ""},
                  {"name": "tvCategory", "value": "sonarr"},
                  {"name": "tvImportedCategory", "value": ""},
                  {"name": "recentTvPriority", "value": 0},
                  {"name": "olderTvPriority", "value": 0},
                  {"name": "initialState", "value": 0},
                  {"name": "sequentialOrder", "value": False},
                  {"name": "firstAndLast", "value": False},
                  {"name": "contentLayout", "value": 0},
              ],
              "implementationName": "qBittorrent",
              "implementation": "QBittorrent",
              "configContract": "QBittorrentSettings",
              "tags": [],
          })

      if prowlarr_api_key:
          wait_for_flaresolverr()

          cloudflare_tag_id = ensure_tag(prowlarr_base_url, prowlarr_api_key, "cloudflare")
          indexer_proxies = api(
              prowlarr_base_url,
              "GET",
              "indexerProxy",
              prowlarr_api_key,
          )
          flaresolverr_proxy = next(
              (proxy for proxy in indexer_proxies if proxy.get("implementation") == "FlareSolverr"),
              None,
          )
          if flaresolverr_proxy:
              fields = flaresolverr_proxy.setdefault("fields", [])
              set_field(fields, "host", "http://127.0.0.1:8191/")
              set_field(fields, "requestTimeout", 60)
              tags = set(flaresolverr_proxy.get("tags", []))
              tags.add(cloudflare_tag_id)
              flaresolverr_proxy["tags"] = sorted(tags)
              api(
                  prowlarr_base_url,
                  "PUT",
                  f"indexerProxy/{flaresolverr_proxy['id']}",
                  prowlarr_api_key,
                  flaresolverr_proxy,
              )
          else:
              api(prowlarr_base_url, "POST", "indexerProxy", prowlarr_api_key, {
                  "enable": True,
                  "name": "FlareSolverr",
                  "fields": [
                      {"name": "host", "value": "http://127.0.0.1:8191/"},
                      {"name": "requestTimeout", "value": 60},
                  ],
                  "implementationName": "FlareSolverr",
                  "implementation": "FlareSolverr",
                  "configContract": "FlareSolverrSettings",
                  "tags": [cloudflare_tag_id],
              })

          applications = api(
              prowlarr_base_url,
              "GET",
              "applications",
              prowlarr_api_key,
          )
          if not any(app.get("implementation") == "Radarr" for app in applications):
              api(prowlarr_base_url, "POST", "applications", prowlarr_api_key, {
                  "syncLevel": "fullSync",
                  "enable": True,
                  "name": "Radarr",
                  "fields": [
                      {"name": "prowlarrUrl", "value": "http://127.0.0.1:9696"},
                      {"name": "baseUrl", "value": "http://127.0.0.1:7878"},
                      {"name": "apiKey", "value": radarr_api_key},
                      {"name": "syncCategories", "value": [2000, 2010, 2020, 2030, 2040, 2045, 2050, 2060, 2070, 2080, 2090]},
                      {"name": "syncRejectBlocklistedTorrentHashesWhileGrabbing", "value": False},
                  ],
                  "implementationName": "Radarr",
                  "implementation": "Radarr",
                  "configContract": "RadarrSettings",
                  "tags": [],
              })

          if not any(app.get("implementation") == "Sonarr" for app in applications):
              api(prowlarr_base_url, "POST", "applications", prowlarr_api_key, {
                  "syncLevel": "fullSync",
                  "enable": True,
                  "name": "Sonarr",
                  "fields": [
                      {"name": "prowlarrUrl", "value": "http://127.0.0.1:9696"},
                      {"name": "baseUrl", "value": "http://127.0.0.1:8989"},
                      {"name": "apiKey", "value": sonarr_api_key},
                      {"name": "syncCategories", "value": [5000, 5010, 5020, 5030, 5040, 5045, 5050, 5090]},
                      {"name": "animeSyncCategories", "value": [5070]},
                      {"name": "syncAnimeStandardFormatSearch", "value": True},
                      {"name": "syncRejectBlocklistedTorrentHashesWhileGrabbing", "value": False},
                  ],
                  "implementationName": "Sonarr",
                  "implementation": "Sonarr",
                  "configContract": "SonarrSettings",
                  "tags": [],
              })

      if sync_profiles_changed:
          api(prowlarr_base_url, "POST", "command", prowlarr_api_key,
              {"name": "ApplicationIndexerSync", "forceSync": True})

      standard_definition = ["SDTV", "WEBRip-480p", "WEBDL-480p", "DVD", "Bluray-480p", "Bluray-576p"]
      hd_720p = ["HDTV-720p", "WEBRip-720p", "Bluray-720p", "WEBDL-720p"]
      hd_1080p = ["HDTV-1080p", "WEBRip-1080p", "Bluray-1080p", "WEBDL-1080p"]
      movie_profile = ensure_quality_profile(
          radarr_base_url, radarr_api_key, "Household Movies 1080p",
          standard_definition + hd_720p + hd_1080p,
      )
      ensure_quality_profile(
          radarr_base_url, radarr_api_key, "Household Movies 4K",
          ["WEBRip-2160p", "Bluray-2160p", "WEBDL-2160p"],
      )
      season_pack_id = ensure_season_pack_format(sonarr_api_key)
      tv_profile = ensure_quality_profile(
          sonarr_base_url, sonarr_api_key, "Household TV Season Packs",
          standard_definition + hd_720p, {season_pack_id: 100},
      )
      ensure_root_folder(radarr_base_url, radarr_api_key, "/srv/media/movies")
      ensure_root_folder(sonarr_base_url, sonarr_api_key, "/srv/media/tv")

      for _ in range(60):
          try:
              status = api(seerr_base_url, "GET", "settings/public", "")
              break
          except OSError:
              time.sleep(1)
      else:
          raise RuntimeError("Timed out waiting for Seerr API")

      if not status["initialized"]:
          print("Finish Seerr setup, then restart media-stack-config.service to link the apps.")
      else:
          seerr_api_key = json.loads(jellyseerr_settings.read_text(encoding="utf-8"))["main"]["apiKey"]
          ensure_seerr_server(
              seerr_api_key, "radarr", 7878, "/srv/media/movies", movie_profile,
              "https://movies.${domain}", {"apiKey": radarr_api_key, "minimumAvailability": "released"},
          )
          ensure_seerr_server(
              seerr_api_key, "sonarr", 8989, "/srv/media/tv", tv_profile,
              "https://tv.${domain}", {"apiKey": sonarr_api_key, "enableSeasonFolders": True},
          )
          main = api(seerr_base_url, "GET", "settings/main", seerr_api_key)
          if not main.get("partialRequestsEnabled"):
              api(seerr_base_url, "POST", "settings/main", seerr_api_key, {"partialRequestsEnabled": True})
      PY
    '';
  };

  services.bazarr = { enable = true; openFirewall = false; };
  systemd.services.bazarr = {
    serviceConfig.UMask = lib.mkForce "0002";
    unitConfig.RequiresMountsFor = [ "/srv/media" ];
    after = [ "radarr.service" "sonarr.service" ];
    wants = [ "radarr.service" "sonarr.service" ];
    preStart = ''
      set -euo pipefail

      cfg=/var/lib/bazarr/config/config.yaml
      db=/var/lib/bazarr/db/bazarr.db
      radarr_cfg=/var/lib/radarr/.config/Radarr/config.xml
      sonarr_cfg=/var/lib/sonarr/.config/NzbDrone/config.xml
      opensubtitlescom_username_file=/run/secrets/bazarr-opensubtitlescom-username
      opensubtitlescom_password_file=/run/secrets/bazarr-opensubtitlescom-password
      subdl_api_key_file=/run/secrets/bazarr-subdl-api-key
      addic7ed_username_file=/run/secrets/bazarr-addic7ed-username
      addic7ed_password_file=/run/secrets/bazarr-addic7ed-password

      [ -f "$cfg" ] || exit 0
      [ -f "$radarr_cfg" ] || exit 0
      [ -f "$sonarr_cfg" ] || exit 0

      radarr_apikey="$(${pkgs.xmlstarlet}/bin/xmlstarlet sel -t -v '/Config/ApiKey' "$radarr_cfg")"
      sonarr_apikey="$(${pkgs.xmlstarlet}/bin/xmlstarlet sel -t -v '/Config/ApiKey' "$sonarr_cfg")"
      opensubtitlescom_username=""
      opensubtitlescom_password=""
      subdl_api_key=""
      addic7ed_username=""
      addic7ed_password=""

      if [ -f "$opensubtitlescom_username_file" ] \
        && [ -f "$opensubtitlescom_password_file" ]; then
        opensubtitlescom_username="$(cat "$opensubtitlescom_username_file")"
        opensubtitlescom_password="$(cat "$opensubtitlescom_password_file")"
      fi
      if [ -f "$subdl_api_key_file" ]; then
        subdl_api_key="$(cat "$subdl_api_key_file")"
      fi
      if [ -f "$addic7ed_username_file" ] \
        && [ -f "$addic7ed_password_file" ]; then
        addic7ed_username="$(cat "$addic7ed_username_file")"
        addic7ed_password="$(cat "$addic7ed_password_file")"
      fi

      export BAZARR_CONFIG="$cfg"
      export BAZARR_DB="$db"
      export RADARR_APIKEY="$radarr_apikey"
      export SONARR_APIKEY="$sonarr_apikey"
      export OPENSUBTITLESCOM_USERNAME="$opensubtitlescom_username"
      export OPENSUBTITLESCOM_PASSWORD="$opensubtitlescom_password"
      export SUBDL_API_KEY="$subdl_api_key"
      export ADDIC7ED_USERNAME="$addic7ed_username"
      export ADDIC7ED_PASSWORD="$addic7ed_password"

      ${pkgs.python3.withPackages (ps: [ ps.pyyaml ])}/bin/python3 <<'PY'
      import json
      import os
      import sqlite3
      from pathlib import Path

      import yaml

      config_path = Path(os.environ["BAZARR_CONFIG"])
      db_path = Path(os.environ["BAZARR_DB"])

      with config_path.open() as fh:
          config = yaml.safe_load(fh) or {}

      general = config.setdefault("general", {})
      enabled_providers = ["embeddedsubtitles", "gestdown"]
      if all((
          os.environ["OPENSUBTITLESCOM_USERNAME"],
          os.environ["OPENSUBTITLESCOM_PASSWORD"],
      )):
          enabled_providers.append("opensubtitlescom")
      if os.environ["SUBDL_API_KEY"]:
          enabled_providers.append("subdl")
      if all((
          os.environ["ADDIC7ED_USERNAME"],
          os.environ["ADDIC7ED_PASSWORD"],
      )):
          enabled_providers.append("addic7ed")

      general.update({
          "enabled_providers": enabled_providers,
          "movie_default_enabled": True,
          "movie_default_profile": 1,
          "serie_default_enabled": True,
          "serie_default_profile": 1,
          "upgrade_subs": False,
          "use_radarr": True,
          "use_sonarr": True,
      })

      radarr = config.setdefault("radarr", {})
      radarr.update({
          "apikey": os.environ["RADARR_APIKEY"],
          "base_url": "/",
          "ip": "127.0.0.1",
          "port": 7878,
          "ssl": False,
      })

      sonarr = config.setdefault("sonarr", {})
      sonarr.update({
          "apikey": os.environ["SONARR_APIKEY"],
          "base_url": "/",
          "ip": "127.0.0.1",
          "port": 8989,
          "ssl": False,
      })

      config.setdefault("podnapisi", {})["verify_ssl"] = True
      config.setdefault("embeddedsubtitles", {}).update({
          "fallback_lang": "en",
          "included_codecs": [],
          "timeout": 600,
      })
      config.setdefault("opensubtitlescom", {}).update({
          "username": os.environ["OPENSUBTITLESCOM_USERNAME"],
          "password": os.environ["OPENSUBTITLESCOM_PASSWORD"],
          "use_hash": True,
          "include_ai_translated": False,
      })
      config.setdefault("subdl", {}).update({
          "api_key": os.environ["SUBDL_API_KEY"],
      })
      config.setdefault("addic7ed", {}).update({
          "username": os.environ["ADDIC7ED_USERNAME"],
          "password": os.environ["ADDIC7ED_PASSWORD"],
          "cookies": "",
          "user_agent": "",
          "vip": False,
      })

      with config_path.open("w") as fh:
          yaml.safe_dump(config, fh, default_flow_style=False, sort_keys=False)

      if db_path.exists():
          profile_items = json.dumps([{
              "id": 1,
              "language": "en",
              "forced": "False",
              "hi": "False",
              "audio_exclude": "False",
          }])
          with sqlite3.connect(db_path) as con:
              con.execute(
                  """
                  insert into table_languages_profiles
                    (profileId, cutoff, originalFormat, items, name, mustContain, mustNotContain, tag)
                  values (?, ?, ?, ?, ?, ?, ?, ?)
                  on conflict(profileId) do update set
                    cutoff = excluded.cutoff,
                    originalFormat = excluded.originalFormat,
                    items = excluded.items,
                    name = excluded.name,
                    mustContain = excluded.mustContain,
                    mustNotContain = excluded.mustNotContain,
                    tag = excluded.tag
                  """,
                  (1, None, None, profile_items, "English", "[]", "[]", None),
              )
              con.execute("update table_settings_languages set enabled = 1 where code2 = 'en'")
              con.execute("update table_shows set profileId = 1 where profileId is null")
              con.execute("update table_movies set profileId = 1 where profileId is null")
      PY

      chown bazarr:bazarr "$cfg"
      [ ! -f "$db" ] || chown bazarr:bazarr "$db"
    '';
  };
  users.users.bazarr.extraGroups = [ "media" ];

  users.users.qbittorrent = {
    isSystemUser = true;
    group = "qbittorrent";
    extraGroups = [ "media" ];
    home = "/var/lib/qbittorrent";
  };
  users.groups.qbittorrent = {};

  systemd.services.qbittorrent = {
    description = "qBittorrent-nox download client";
    after = [ "network.target" ];
    unitConfig.RequiresMountsFor = [ "/srv/downloads" ];
    wantedBy = [ "multi-user.target" ];
    preStart = ''
      cfg=/var/lib/qbittorrent/qBittorrent/config/qBittorrent.conf
      if [ ! -f "$cfg" ]; then
        mkdir -p "$(dirname "$cfg")"
        cat > "$cfg" <<'EOF'
[BitTorrent]
Session\DefaultSavePath=/srv/downloads/
Session\TempPath=/srv/downloads/incomplete/
[Preferences]
EOF
      fi

      tmp="$(mktemp)"
      while IFS= read -r line; do
        case "''${line%%=*}" in
          Session\\DefaultSavePath|Session\\FileUMask|Session\\GlobalMaxInactiveSeedingMinutes|Session\\GlobalMaxRatio|Session\\GlobalMaxSeedingMinutes|Session\\ShareLimitAction|Session\\TempPath|Session\\TempPathEnabled|WebUI\\Address|WebUI\\LocalHostAuth|WebUI\\AuthSubnetWhitelist|WebUI\\AuthSubnetWhitelistEnabled|WebUI\\UseUPnP)
            continue
            ;;
        esac
        printf '%s\n' "$line"
      done < "$cfg" > "$tmp"
      cat >> "$tmp" <<'EOF'
[BitTorrent]
Session\DefaultSavePath=/srv/downloads/
Session\FileUMask=2
Session\GlobalMaxInactiveSeedingMinutes=0
Session\GlobalMaxRatio=0
Session\GlobalMaxSeedingMinutes=0
Session\ShareLimitAction=0
Session\TempPath=/srv/downloads/incomplete/
Session\TempPathEnabled=true

[Preferences]
WebUI\Address=127.0.0.1
WebUI\LocalHostAuth=false
WebUI\AuthSubnetWhitelist=127.0.0.1/32
WebUI\AuthSubnetWhitelistEnabled=true
WebUI\UseUPnP=false
EOF
      cat "$tmp" > "$cfg"
      rm -f "$tmp"
    '';
    serviceConfig = {
      User = "qbittorrent";
      Group = "qbittorrent";
      ExecStart = "${pkgs.qbittorrent-nox}/bin/qbittorrent-nox --webui-port=8080 --profile=/var/lib/qbittorrent";
      Restart = "on-failure";
      StateDirectory = "qbittorrent";
      UMask = "0002";
    };
  };
}
