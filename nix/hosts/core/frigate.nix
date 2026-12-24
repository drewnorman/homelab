{
  config,
  lib,
  pkgs,
  hostMeta,
  coreSettings,
  ...
}:

let
  inherit (coreSettings) externalStorageDevice frigateContainerIp;

  frigateConfig = pkgs.writeText "frigate-config.yml" (
    lib.replaceStrings
      [ "@MQTT_HOST@" "@CAMERA_1_HOST@" "@CAMERA_2_HOST@" "@PAN_V2_HOST@" ]
      [
        hostMeta.ip
        hostMeta.frigate.camera1
        hostMeta.frigate.camera2
        (hostMeta.frigate.panV2
          or (throw "Set frigate.panV2 to the Pan v2 DHCP reservation in the household network configuration.")
        )
      ]
      (builtins.readFile ../../assets/frigate/config.yml)
  );
  frigatePrepare = pkgs.writeShellApplication {
    name = "frigate-prepare";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    text = ''
      set -euo pipefail
      actual_uuid="$(findmnt -nr -M /srv/storage/external -t ext4 -o UUID || true)"
      if [ "$actual_uuid" != "${lib.removePrefix "/dev/disk/by-uuid/" externalStorageDevice}" ]; then
        echo "Frigate recordings require the expected external SSD mount" >&2
        exit 1
      fi
      install -d -m 0700 /srv/storage/external/cameras/frigate
      install -d -m 0700 /var/lib/frigate/config
      install -m 0600 ${frigateConfig} /var/lib/frigate/config/config.yml
    '';
  };
in
{
  sops.secrets.frigate-cam1-rtsp-user = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-cam1-rtsp-password = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-cam2-rtsp-user = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-cam2-rtsp-password = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-pan-v2-rtsp-user = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };
  sops.secrets.frigate-pan-v2-rtsp-password = {
    sopsFile = ../../secrets/frigate.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-frigate.service" ];
  };

  sops.templates."frigate.env" = {
    owner = "root";
    mode = "0400";
    content = ''
      FRIGATE_CAM1_RTSP_USER=${config.sops.placeholder.frigate-cam1-rtsp-user}
      FRIGATE_CAM1_RTSP_PASSWORD=${config.sops.placeholder.frigate-cam1-rtsp-password}
      FRIGATE_CAM2_RTSP_USER=${config.sops.placeholder.frigate-cam2-rtsp-user}
      FRIGATE_CAM2_RTSP_PASSWORD=${config.sops.placeholder.frigate-cam2-rtsp-password}
      FRIGATE_PAN_V2_RTSP_USER=${config.sops.placeholder.frigate-pan-v2-rtsp-user}
      FRIGATE_PAN_V2_RTSP_PASSWORD=${config.sops.placeholder.frigate-pan-v2-rtsp-password}
      FRIGATE_MQTT_PASSWORD=${config.sops.placeholder.mqtt-frigate-password}
    '';
  };

  virtualisation.oci-containers.containers.frigate = {
    image = "ghcr.io/blakeblackshear/frigate:0.18.4@sha256:8fb6d291e58e6ace8bf597a88090b54a4227f01f52573f3c7aec421e3de9821b";
    environmentFiles = [ config.sops.templates."frigate.env".path ];
    ports = [
      "127.0.0.1:8971:8971"
      "127.0.0.1:8554:8554"
    ];
    volumes = [
      "/var/lib/frigate/config:/config"
      "/srv/storage/external/cameras/frigate:/media/frigate"
      "/etc/localtime:/etc/localtime:ro"
    ];
    environment.TZ = config.time.timeZone;
    extraOptions = [
      "--network=podman"
      "--ip=${frigateContainerIp}"
      "--shm-size=512m"
      "--tmpfs=/tmp/cache:rw,size=1g"
      "--security-opt=no-new-privileges"
    ];
  };
  systemd.services.podman-frigate = {
    after = [ "srv-storage-external.mount" ];
    requires = [ "srv-storage-external.mount" ];
    serviceConfig.ExecStartPre = lib.mkBefore [
      "${frigatePrepare}/bin/frigate-prepare"
    ];
  };
}
