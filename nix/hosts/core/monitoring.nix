{
  config,
  lib,
  pkgs,
  hostMeta,
  coreSettings,
  ...
}:

let
  inherit (coreSettings)
    domain
    externalScheme
    local
    grafanaProxyDirectory
    grafanaSocket
    ;

  inherit (import ./dashboards.nix { inherit pkgs; }) mkPanel mkDashboard mkDashboardDir;
  networkMonitoring = import ./network-monitoring.nix {
    inherit
      lib
      hostMeta
      domain
      mkPanel
      mkDashboard
      ;
    inherit (local) blackbox;
  };
  dashboardDir = mkDashboardDir networkMonitoring;
in
{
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

  users.groups.grafana-proxy = { };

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
      configFile = pkgs.writeText "blackbox.yml" (
        builtins.toJSON {
          modules = networkMonitoring.probeModules // {
            http_2xx = {
              prober = "http";
              timeout = "5s";
              http = {
                preferred_ip_protocol = "ip4";
                follow_redirects = true;
              };
            };
          };
        }
      );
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
        static_configs = [ { targets = [ local.prometheus ]; } ];
      }
      {
        job_name = "node";
        static_configs = [
          {
            targets = [ "127.0.0.1:9100" ];
            labels.host = "core";
          }
        ];
      }
      {
        job_name = "blackbox";
        metrics_path = "/probe";
        params.module = [ "http_2xx" ];
        static_configs = [
          {
            targets = [ "https://grafana.${domain}" ];
            labels = {
              service = "grafana";
              tier = "admin";
            };
          }
          {
            targets = [ "https://logs.${domain}" ];
            labels = {
              service = "logs";
              tier = "admin";
            };
          }
          {
            targets = [ "https://prometheus.${domain}" ];
            labels = {
              service = "prometheus";
              tier = "admin";
            };
          }
          {
            targets = [ "https://alerts.${domain}" ];
            labels = {
              service = "alertmanager";
              tier = "admin";
            };
          }
          {
            targets = [ "https://house.${domain}" ];
            labels = {
              service = "home-assistant";
              tier = "home";
            };
          }
          {
            targets = [ "http://${local.frigate}/" ];
            labels = {
              service = "frigate";
              tier = "home";
            };
          }
          {
            targets = [ "https://watch.${domain}" ];
            labels = {
              service = "jellyfin";
              tier = "media";
            };
          }
          {
            targets = [ "https://movies.${domain}" ];
            labels = {
              service = "radarr";
              tier = "media";
            };
          }
          {
            targets = [ "https://tv.${domain}" ];
            labels = {
              service = "sonarr";
              tier = "media";
            };
          }
          {
            targets = [ "https://indexers.${domain}" ];
            labels = {
              service = "prowlarr";
              tier = "media";
            };
          }
          {
            targets = [ "https://subtitles.${domain}" ];
            labels = {
              service = "bazarr";
              tier = "media";
            };
          }
          {
            targets = [ "https://torrents.${domain}" ];
            labels = {
              service = "qbittorrent";
              tier = "downloads";
            };
          }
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
    ]
    ++ networkMonitoring.scrapeConfigs;
    alertmanagers = [
      {
        scheme = "http";
        static_configs = [ { targets = [ local.alertmanager ]; } ];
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
          group_by = [
            "alertname"
            "host"
            "service"
          ];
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
}
