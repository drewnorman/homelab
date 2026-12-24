{ pkgs, ... }:

{
  users.users.qbittorrent = {
    isSystemUser = true;
    group = "qbittorrent";
    extraGroups = [ "media" ];
    home = "/var/lib/qbittorrent";
  };
  users.groups.qbittorrent = { };

  systemd.services.qbittorrent = {
    description = "qBittorrent-nox download client";
    after = [ "network.target" ];
    unitConfig.RequiresMountsFor = [ "/srv/downloads" ];
    wantedBy = [ "multi-user.target" ];
    preStart = ''
            cfg=/var/lib/qbittorrent/qBittorrent/config/qBittorrent.conf
            if [ ! -f "$cfg" ]; then
              mkdir -p "$(dirname "$cfg")"
              cat > "$cfg" <<'EOF'
      [BitTorrent]
      Session\DefaultSavePath=/srv/downloads/
      Session\TempPath=/srv/downloads/incomplete/
      [Preferences]
      EOF
            fi

            tmp="$(mktemp)"
            while IFS= read -r line; do
              case "''${line%%=*}" in
                Session\\DefaultSavePath|Session\\FileUMask|Session\\GlobalMaxInactiveSeedingMinutes|Session\\GlobalMaxRatio|Session\\GlobalMaxSeedingMinutes|Session\\ShareLimitAction|Session\\TempPath|Session\\TempPathEnabled|WebUI\\Address|WebUI\\LocalHostAuth|WebUI\\AuthSubnetWhitelist|WebUI\\AuthSubnetWhitelistEnabled|WebUI\\UseUPnP)
                  continue
                  ;;
              esac
              printf '%s\n' "$line"
            done < "$cfg" > "$tmp"
            cat >> "$tmp" <<'EOF'
      [BitTorrent]
      Session\DefaultSavePath=/srv/downloads/
      Session\FileUMask=2
      Session\GlobalMaxInactiveSeedingMinutes=0
      Session\GlobalMaxRatio=0
      Session\GlobalMaxSeedingMinutes=0
      Session\ShareLimitAction=0
      Session\TempPath=/srv/downloads/incomplete/
      Session\TempPathEnabled=true

      [Preferences]
      WebUI\Address=127.0.0.1
      WebUI\LocalHostAuth=false
      WebUI\AuthSubnetWhitelist=127.0.0.1/32
      WebUI\AuthSubnetWhitelistEnabled=true
      WebUI\UseUPnP=false
      EOF
            cat "$tmp" > "$cfg"
            rm -f "$tmp"
    '';
    serviceConfig = {
      User = "qbittorrent";
      Group = "qbittorrent";
      ExecStart = "${pkgs.qbittorrent-nox}/bin/qbittorrent-nox --webui-port=8080 --profile=/var/lib/qbittorrent";
      Restart = "on-failure";
      StateDirectory = "qbittorrent";
      UMask = "0002";
    };
  };
}
