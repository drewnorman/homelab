{ pkgs, coreSettings }:

let
  inherit (coreSettings) domain local grafanaHealthUrl;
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
in
  dashyConfig
