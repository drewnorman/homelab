{
  lib,
  pkgs,
  hostMeta,
  coreSettings,
  ...
}:

let
  inherit (coreSettings) local syslogPort netflowPort;

  netflowDirectory = "/var/lib/netflow";
in
{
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
}
