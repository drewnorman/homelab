{
  config,
  lib,
  pkgs,
  ...
}:

{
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

  services.seerr = {
    enable = true;
    # Jellyfin 12 disables legacy authorization. Retire this patch once Seerr
    # uses the current header for logout and scopes avatar credentials to Jellyfin.
    package = pkgs.seerr.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ../../modules/seerr-jellyfin-auth.patch ];
    });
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

  services.radarr = {
    enable = true;
    group = "media";
    openFirewall = false;
  };
  services.sonarr = {
    enable = true;
    group = "media";
    openFirewall = false;
  };
  systemd.services.radarr.unitConfig.RequiresMountsFor = [
    "/srv/media"
    "/srv/downloads"
  ];
  systemd.services.sonarr.unitConfig.RequiresMountsFor = [
    "/srv/media"
    "/srv/downloads"
  ];
  systemd.services.radarr.serviceConfig.UMask = lib.mkForce "0002";
  systemd.services.sonarr.serviceConfig.UMask = lib.mkForce "0002";
  services.prowlarr = {
    enable = true;
    openFirewall = false;
  };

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
}
