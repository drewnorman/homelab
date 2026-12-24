{ lib, deployment }:
rec {
  inherit (deployment) domain externalStorageDevice;
  baseDn = lib.concatMapStringsSep "," (part: "dc=${part}") (lib.splitString "." domain);
  enableTls = true;
  customAutheliaLogin = true;
  externalScheme = if enableTls then "https" else "http";

  syslogPort = 1514;
  netflowPort = 2055;

  grafanaProxyDirectory = "/run/grafana/proxy";
  grafanaSocket = "${grafanaProxyDirectory}/grafana.sock";
  grafanaHealthPort = 13000;
  grafanaHealthUrl = "http://127.0.0.1:${toString grafanaHealthPort}/health";

  # Keep Frigate's broker access scoped to its address on the default Podman bridge.
  frigateContainerIp = "10.88.255.254";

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
}
