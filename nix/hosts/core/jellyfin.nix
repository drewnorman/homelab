{
  config,
  lib,
  pkgs,
  pkgsJellyfin,
  coreSettings,
  ...
}:

let
  inherit (coreSettings) domain baseDn;

  webRoot = "${pkgsJellyfin.jellyfin-web}/share/jellyfin-web";
  subtitleWeb = pkgs.runCommand "jellyfin-web-subtitle-defaults" { } ''
    ${pkgs.nodejs}/bin/node ${../../modules/jellyfin-subtitles.mjs} ${webRoot} "$out"
  '';

  jellyfinLdapPluginVersion = "22.0.0.0";
  jellyfinLdapPluginZip = pkgs.fetchurl {
    url = "https://repo.jellyfin.org/files/plugin/ldap-authentication/ldap-authentication_${jellyfinLdapPluginVersion}.zip";
    hash = "sha256-wjhsABvkOcmUYoCgLWJhDynjJdQJToO9MSId4/eqIK4=";
  };
  jellyfinLdapConfig = pkgs.writers.writePython3Bin "jellyfin-ldap-config" { } (
    lib.removePrefix "#!/usr/bin/env python3\n" (
      builtins.readFile ../../modules/jellyfin-ldap-config.py
    )
  );
  jellyfinEnhancedPluginVersion = "11.11.0.0";
  jellyfinEnhancedPluginZip = pkgs.fetchurl {
    url = "https://github.com/n00bcodr/Jellyfin-Enhanced/releases/download/${jellyfinEnhancedPluginVersion}/Jellyfin.Plugin.JellyfinEnhanced_10.11.0.zip";
    hash = "sha256-YmKWsQ4VyLO9cb2RxO2Q5A7TMq8BMWYcLsCEpoMGXNM=";
  };

  jellyfinLdapSetup = pkgs.writeShellApplication {
    name = "jellyfin-ldap-setup";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnused
      pkgs.python3
      pkgs.unzip
    ];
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
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.python3
      pkgs.unzip
    ];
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
in
{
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
    # Overlay only the two web assets in Jellyfin's private mount namespace.
    serviceConfig.BindReadOnlyPaths = [
      "${subtitleWeb}/index.html:${webRoot}/index.html"
      "${subtitleWeb}/main.jellyfin.bundle.js:${webRoot}/main.jellyfin.bundle.js"
    ];
    serviceConfig.ExecStartPre = [
      "+${jellyfinLdapSetup}/bin/jellyfin-ldap-setup"
      "+${jellyfinEnhancedSetup}/bin/jellyfin-enhanced-setup"
    ];
  };
}
