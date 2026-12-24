{
  config,
  lib,
  hostMeta,
  coreSettings,
  ...
}:

let
  inherit (coreSettings)
    domain
    syslogPort
    netflowPort
    frigateContainerIp
    ;
in
{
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

  sops.secrets.tailscale-auth-key = {
    sopsFile = ../../secrets/edge.yaml;
    owner = "root";
  };

  services.tailscale = {
    enable = true;
    authKeyFile = config.sops.secrets.tailscale-auth-key.path;
    useRoutingFeatures = "server";
    extraUpFlags = [
      "--accept-dns=false"
    ]
    ++ lib.optional (
      hostMeta.tailscaleRoutes != [ ]
    ) "--advertise-routes=${lib.concatStringsSep "," hostMeta.tailscaleRoutes}";
  };

  services.adguardhome = {
    enable = true;
    openFirewall = false;
    host = "127.0.0.1";
    port = 3001;
    mutableSettings = false;
    settings = {
      users = [ ];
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
        blocked_hosts = [
          "version.bind"
          "id.server"
          "hostname.bind"
        ];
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
        {
          domain = domain;
          answer = hostMeta.ip;
          enabled = true;
        }
        {
          domain = "*.${domain}";
          answer = hostMeta.ip;
          enabled = true;
        }
      ];
      filters = [
        {
          enabled = true;
          id = 1;
          url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
          name = "AdGuard DNS filter";
        }
        {
          enabled = false;
          id = 2;
          url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_2.txt";
          name = "AdAway Default Blocklist";
        }
        {
          enabled = true;
          id = 1776125343;
          url = "https://small.oisd.nl/";
          name = "OISD Small";
        }
        {
          enabled = true;
          id = 1776125344;
          url = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/pro.plus.txt";
          name = "HaGeZi Pro++";
        }
        {
          enabled = true;
          id = 1776125345;
          url = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/tif.txt";
          name = "HaGeZi TIF";
        }
      ];
      user_rules = [
        "||darnobedienceupscale.com^"
        "||nublet.shop^"
        "||janitorprecisiontrio.com^"
        "||rhussvelter.com^"
        "||matarketogen.qpon^"
      ];
      trusted_proxies = [
        "127.0.0.0/8"
        "::1/128"
      ];
    };
  };
}
