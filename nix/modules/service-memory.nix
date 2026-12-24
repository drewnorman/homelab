{
  config,
  lib,
  pkgs,
  ...
}:
let
  units = [
    "adguardhome"
    "alertmanager"
    "alloy"
    "authelia-main"
    "bazarr"
    "grafana"
    "home-assistant"
    "jellyfin"
    "lldap"
    "loki"
    "mosquitto"
    "netflow-collector"
    "nginx"
    "openai-policy-gateway"
    "prometheus"
    "prowlarr"
    "qbittorrent"
    "radarr"
    "seerr"
    "sonarr"
    "tailscaled"
    "wyoming-faster-whisper-house"
    "wyoming-openwakeword"
    "wyoming-piper-house"
  ]
  ++ map (name: "podman-${name}") (
    builtins.attrNames config.virtualisation.oci-containers.containers
  );
  node = config.services.prometheus.exporters.node;
  directory = "/run/prometheus-node-exporter";
in
{
  services.prometheus.exporters.node.extraFlags = [
    "--collector.textfile.directory=${directory}"
  ];

  systemd.timers.homelab-memory = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnActiveSec = "1s";
      OnUnitActiveSec = "30s";
      AccuracySec = "1s";
    };
  };

  systemd.services.homelab-memory = {
    description = "Export per-service memory use for Prometheus";
    after = [ "prometheus-node-exporter.service" ];
    requires = [ "prometheus-node-exporter.service" ];
    serviceConfig = {
      Type = "oneshot";
      User = node.user;
      Group = node.group;
      WorkingDirectory = directory;
      ProtectSystem = "strict";
      ReadWritePaths = [ directory ];
      NoNewPrivileges = true;
      PrivateNetwork = true;
      ProtectControlGroups = true;
    };
    script = ''
      ${pkgs.python3}/bin/python3 ${./service-memory.py} ${lib.escapeShellArgs units} > memory.tmp
      mv -f memory.tmp memory.prom
    '';
  };
}
