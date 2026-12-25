{ pkgs }:

let
  prometheusDatasource = {
    type = "prometheus";
    uid = "prometheus";
  };
  mkTarget = expr: {
    inherit expr;
    refId = "A";
  };
  mkPanel =
    id: type: title: gridPos: expr: extra:
    {
      inherit
        id
        type
        title
        gridPos
        ;
      datasource = prometheusDatasource;
      targets = [ (mkTarget expr) ];
    }
    // extra;
  mkDashboard =
    uid: title: panels: extra:
    pkgs.writeText "${uid}.json" (
      builtins.toJSON (
        {
          inherit uid title panels;
          tags = [
            "homelab"
            "monitoring"
          ];
          timezone = "browser";
          refresh = "30s";
          schemaVersion = 39;
          version = 1;
          time = {
            from = "now-6h";
            to = "now";
          };
        }
        // extra
      )
    );
in
{
  inherit mkPanel mkDashboard;

  mkDashboardDir =
    networkMonitoring:
    pkgs.linkFarm "homelab-grafana-dashboards" (
      [
        {
          name = "homelab-overview.json";
          path = mkDashboard "homelab-overview" "Homelab Overview" [
            (mkPanel 1 "stat" "Critical Alerts" {
              h = 4;
              w = 6;
              x = 0;
              y = 0;
            } "count(ALERTS{alertstate=\"firing\",severity=\"critical\"})" { })
            (mkPanel 2 "stat" "Warning Alerts" {
              h = 4;
              w = 6;
              x = 6;
              y = 0;
            } "count(ALERTS{alertstate=\"firing\",severity=\"warning\"})" { })
            (mkPanel 3 "stat" "Services Down" {
              h = 4;
              w = 6;
              x = 12;
              y = 0;
            } "count(probe_success{job=\"blackbox\"} == 0)" { })
            (mkPanel 4 "stat" "TLS Days Remaining"
              {
                h = 4;
                w = 6;
                x = 18;
                y = 0;
              }
              "(min(probe_ssl_earliest_cert_expiry{job=\"blackbox\"}) - time()) / 86400"
              { fieldConfig.defaults.unit = "d"; }
            )
            (mkPanel 5 "table" "Service Status" {
              h = 8;
              w = 12;
              x = 0;
              y = 4;
            } "probe_success{job=\"blackbox\"}" { })
            (mkPanel 6 "timeseries" "HTTP Latency" {
              h = 8;
              w = 12;
              x = 12;
              y = 4;
            } "probe_duration_seconds{job=\"blackbox\"}" { fieldConfig.defaults.unit = "s"; })
            (mkPanel 7 "timeseries" "Key Filesystem Usage"
              {
                h = 8;
                w = 12;
                x = 0;
                y = 12;
              }
              "100 * (1 - (node_filesystem_avail_bytes{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\",fstype!=\"rootfs\"} / node_filesystem_size_bytes{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\",fstype!=\"rootfs\"}))"
              { fieldConfig.defaults.unit = "percent"; }
            )
            (mkPanel 8 "table" "Failed Systemd Units" {
              h = 8;
              w = 12;
              x = 12;
              y = 12;
            } "node_systemd_unit_state{job=\"node\",host=\"core\",state=\"failed\"}" { })
          ] { links = [ (networkMonitoring.dashboardLink "network-overview" "Network Overview") ]; };
        }
        {
          name = "homelab-host-health.json";
          path = mkDashboard "homelab-host-health" "Host Health" [
            (mkPanel 1 "timeseries" "CPU Busy"
              {
                h = 8;
                w = 12;
                x = 0;
                y = 0;
              }
              "100 * (1 - avg(rate(node_cpu_seconds_total{job=\"node\",mode=\"idle\",host=\"core\"}[5m])))"
              { fieldConfig.defaults.unit = "percent"; }
            )
            (mkPanel 2 "timeseries" "Memory Used"
              {
                h = 8;
                w = 12;
                x = 12;
                y = 0;
              }
              "100 * (1 - (node_memory_MemAvailable_bytes{job=\"node\",host=\"core\"} / node_memory_MemTotal_bytes{job=\"node\",host=\"core\"}))"
              { fieldConfig.defaults.unit = "percent"; }
            )
            (mkPanel 3 "timeseries" "Load Average" {
              h = 8;
              w = 12;
              x = 0;
              y = 8;
            } "node_load1{job=\"node\",host=\"core\"}" { })
            (mkPanel 4 "timeseries" "Memory Pressure (Full Stalls)"
              {
                h = 8;
                w = 12;
                x = 12;
                y = 8;
              }
              "rate(node_pressure_memory_stalled_seconds_total{job=\"node\",host=\"core\"}[5m])"
              { fieldConfig.defaults.unit = "percentunit"; }
            )
            (mkPanel 5 "timeseries" "Disk IO Time"
              {
                h = 8;
                w = 12;
                x = 0;
                y = 16;
              }
              "rate(node_disk_io_time_seconds_total{job=\"node\",host=\"core\"}[5m])"
              { fieldConfig.defaults.unit = "percentunit"; }
            )
            (mkPanel 6 "timeseries" "Network Throughput"
              {
                h = 8;
                w = 12;
                x = 12;
                y = 16;
              }
              "rate(node_network_receive_bytes_total{job=\"node\",host=\"core\",device!~\"lo|veth.*|docker.*|br-.*\"}[5m]) + rate(node_network_transmit_bytes_total{job=\"node\",host=\"core\",device!~\"lo|veth.*|docker.*|br-.*\"}[5m])"
              { fieldConfig.defaults.unit = "Bps"; }
            )
            (mkPanel 7 "timeseries" "Service Memory (Anonymous + Shared)"
              {
                h = 10;
                w = 24;
                x = 0;
                y = 24;
              }
              ""
              {
                fieldConfig.defaults.unit = "bytes";
                description = "Excludes disk cache. The FFmpeg line is a subset of Frigate, measured from process RSS.";
                targets = [
                  {
                    refId = "A";
                    legendFormat = "{{service}}";
                    expr = ''sum by (service) (homelab_service_memory_bytes{job="node",host="core",kind=~"anon|shmem"})'';
                  }
                  {
                    refId = "B";
                    legendFormat = "frigate / FFmpeg (anonymous)";
                    expr = ''homelab_frigate_ffmpeg_anonymous_bytes{job="node",host="core"}'';
                  }
                ];
              }
            )
            (mkPanel 8 "timeseries" "Service Memory (Including Cache)"
              {
                h = 10;
                w = 24;
                x = 0;
                y = 34;
              }
              ""
              {
                fieldConfig.defaults.unit = "bytes";
                targets = [
                  {
                    refId = "A";
                    legendFormat = "{{service}}";
                    expr = ''homelab_service_memory_current_bytes{job="node",host="core"}'';
                  }
                ];
              }
            )
            (mkPanel 9 "timeseries" "Frigate anonymous RSS by process group"
              {
                h = 10;
                w = 24;
                x = 0;
                y = 44;
              }
              ""
              {
                fieldConfig.defaults.unit = "bytes";
                description = "Compare trends within each group. Shared anonymous pages can appear in multiple workers. Use the service chart for the cgroup total.";
                targets = [
                  {
                    refId = "A";
                    legendFormat = "{{group}}";
                    expr = ''homelab_frigate_process_anonymous_bytes{job="node",host="core"}'';
                  }
                ];
              }
            )
            (mkPanel 10 "timeseries" "Frigate process counts"
              {
                h = 8;
                w = 12;
                x = 0;
                y = 54;
              }
              ""
              {
                fieldConfig.defaults.decimals = 0;
                targets = [
                  {
                    refId = "A";
                    legendFormat = "{{group}}";
                    expr = ''homelab_frigate_processes{job="node",host="core"}'';
                  }
                ];
              }
            )
            (mkPanel 11 "timeseries" "Frigate FFmpeg worker age"
              {
                h = 8;
                w = 12;
                x = 12;
                y = 54;
              }
              ""
              {
                fieldConfig.defaults.unit = "s";
                description = "A drop in the youngest age indicates a new worker. Compare with counts and RSS to distinguish worker turnover from growth.";
                targets = [
                  {
                    refId = "A";
                    legendFormat = "{{group}} / {{worker}}";
                    expr = ''homelab_frigate_ffmpeg_age_seconds{job="node",host="core"}'';
                  }
                ];
              }
            )
          ] { };
        }
        {
          name = "homelab-service-health.json";
          path = mkDashboard "homelab-service-health" "Service Health" [
            (mkPanel 1 "table" "Endpoint Status" {
              h = 8;
              w = 24;
              x = 0;
              y = 0;
            } "probe_success{job=\"blackbox\"}" { })
            (mkPanel 2 "timeseries" "Endpoint Latency" {
              h = 8;
              w = 12;
              x = 0;
              y = 8;
            } "probe_duration_seconds{job=\"blackbox\"}" { fieldConfig.defaults.unit = "s"; })
            (mkPanel 3 "timeseries" "HTTP Status Codes" {
              h = 8;
              w = 12;
              x = 12;
              y = 8;
            } "probe_http_status_code{job=\"blackbox\"}" { })
            (mkPanel 4 "timeseries" "TLS Expiry Days"
              {
                h = 8;
                w = 24;
                x = 0;
                y = 16;
              }
              "(probe_ssl_earliest_cert_expiry{job=\"blackbox\"} - time()) / 86400"
              { fieldConfig.defaults.unit = "d"; }
            )
          ] { };
        }
        {
          name = "homelab-storage-media.json";
          path = mkDashboard "homelab-storage-media" "Storage & Media" [
            (mkPanel 1 "timeseries" "Filesystem Usage"
              {
                h = 8;
                w = 12;
                x = 0;
                y = 0;
              }
              "100 * (1 - (node_filesystem_avail_bytes{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\",fstype!=\"rootfs\"} / node_filesystem_size_bytes{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\",fstype!=\"rootfs\"}))"
              { fieldConfig.defaults.unit = "percent"; }
            )
            (mkPanel 2 "timeseries" "Inode Usage"
              {
                h = 8;
                w = 12;
                x = 12;
                y = 0;
              }
              "100 * (1 - (node_filesystem_files_free{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\"} / node_filesystem_files{job=\"node\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\"}))"
              { fieldConfig.defaults.unit = "percent"; }
            )
            (mkPanel 3 "table" "Read-only Mounts"
              {
                h = 8;
                w = 12;
                x = 0;
                y = 8;
              }
              "node_filesystem_readonly{job=\"node\",host=\"core\",mountpoint=~\"/|/srv/media|/srv/downloads|/srv/storage/external\"}"
              { }
            )
            (mkPanel 4 "timeseries" "Disk Read/Write"
              {
                h = 8;
                w = 12;
                x = 12;
                y = 8;
              }
              "rate(node_disk_read_bytes_total{job=\"node\",host=\"core\"}[5m]) + rate(node_disk_written_bytes_total{job=\"node\",host=\"core\"}[5m])"
              { fieldConfig.defaults.unit = "Bps"; }
            )
          ] { };
        }
      ]
      ++ networkMonitoring.dashboards
    );
}
