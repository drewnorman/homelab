{ lib, pkgs, ... }:

let
  python = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
  configureBazarr = "${python}/bin/python3 ${../../modules/bazarr-config.py}";
in
{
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

  services.bazarr = {
    enable = true;
    openFirewall = false;
  };
  systemd.services.bazarr = {
    serviceConfig.UMask = lib.mkForce "0002";
    unitConfig.RequiresMountsFor = [ "/srv/media" ];
    after = [
      "radarr.service"
      "sonarr.service"
    ];
    wants = [
      "radarr.service"
      "sonarr.service"
    ];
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
      # The service user can manage subtitles even when the Arr configs are private.
      ${configureBazarr} "$cfg"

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

      export RADARR_APIKEY="$radarr_apikey"
      export SONARR_APIKEY="$sonarr_apikey"
      export OPENSUBTITLESCOM_USERNAME="$opensubtitlescom_username"
      export OPENSUBTITLESCOM_PASSWORD="$opensubtitlescom_password"
      export SUBDL_API_KEY="$subdl_api_key"
      export ADDIC7ED_USERNAME="$addic7ed_username"
      export ADDIC7ED_PASSWORD="$addic7ed_password"

      ${configureBazarr} "$cfg" --providers "$db"

      chown bazarr:bazarr "$cfg"
      [ ! -f "$db" ] || chown bazarr:bazarr "$db"
    '';
  };
  users.users.bazarr.extraGroups = [ "media" ];
}
