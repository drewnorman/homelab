{ pkgs, pkgsJellyfin }:

let
  ldapVersion = "24.0.0.0";
  enhancedVersion = "12.20.0.0";
  webRoot = "${pkgsJellyfin.jellyfin-web}/share/jellyfin-web";
in
{
  inherit webRoot;
  server = pkgsJellyfin.jellyfin;
  subtitleWeb = pkgs.runCommand "jellyfin-web-subtitle-defaults" { } ''
    ${pkgs.nodejs}/bin/node ${../../modules/jellyfin-subtitles.mjs} ${webRoot} "$out"
  '';

  ldapDir = "LDAP Authentication_${ldapVersion}";
  ldapZip = pkgs.fetchurl {
    url = "https://repo.jellyfin.org/files/plugin/ldap-authentication/ldap-authentication_${ldapVersion}.zip";
    hash = "sha256-O+H51qbOnqN15VbdMBNtF4qNvjXL6GbTDTRR3D/36AQ=";
  };

  enhancedDir = "Jellyfin Enhanced_${enhancedVersion}";
  enhancedZip = pkgs.fetchurl {
    url = "https://github.com/n00bcodr/Jellyfin-Enhanced/releases/download/${enhancedVersion}/Jellyfin.Plugin.JellyfinEnhanced_12.0.0.zip";
    hash = "sha256-btlu0LJmxiV1Fn0J1kLMdInyjAYcLZXDWb4Pac2BgVM=";
  };
}
