{
  lib,
  pkgs,
  coreSettings,
  ...
}:

let
  inherit (coreSettings) externalStorageDevice;

  mediaGroup = 1000;

  externalStorage = {
    enable = true;
    device = externalStorageDevice;
    mountPoint = "/srv/storage/external";
    fsType = "ext4";
    options = [
      "nofail"
      "x-systemd.automount"
    ];
    media = {
      mountPoint = "/srv/media";
      source = "/srv/storage/external/media";
      fsType = "ext4";
      options = [
        "bind"
        "nofail"
        "x-systemd.requires-mounts-for=/srv/storage/external"
      ];
    };
    downloads = {
      mountPoint = "/srv/downloads";
      source = "/srv/storage/external/downloads";
      fsType = "ext4";
      options = [
        "bind"
        "nofail"
        "x-systemd.requires-mounts-for=/srv/storage/external"
      ];
    };
  };

  externalStoragePermissions = pkgs.writeShellApplication {
    name = "external-storage-permissions";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
    ];
    text = ''
      set -euo pipefail

      for path in /srv/media /srv/downloads; do
        [ -d "$path" ] || continue
        chown -R root:media "$path"
        find "$path" -type d -exec chmod 2775 {} +
        find "$path" -type f -exec chmod g+rw {} +
      done
    '';
  };
in
{
  users.groups.media = {
    gid = mediaGroup;
  };

  fileSystems = lib.optionalAttrs externalStorage.enable {
    ${externalStorage.mountPoint} = {
      device = externalStorage.device;
      fsType = externalStorage.fsType;
      options = externalStorage.options;
    };
    ${externalStorage.media.mountPoint} = {
      device = externalStorage.media.source;
      fsType = "none";
      options = externalStorage.media.options;
    };
    ${externalStorage.downloads.mountPoint} = {
      device = externalStorage.downloads.source;
      fsType = "none";
      options = externalStorage.downloads.options;
    };
  };

  systemd.services.external-storage-permissions = lib.mkIf externalStorage.enable {
    description = "Normalize external media SSD ownership";
    after = [
      "srv-media.mount"
      "srv-downloads.mount"
    ];
    requires = [
      "srv-media.mount"
      "srv-downloads.mount"
    ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${externalStoragePermissions}/bin/external-storage-permissions";
    };
  };
}
