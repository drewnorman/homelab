{ config, hostMeta, ... }:

{
  sops.secrets.mqtt-home-assistant-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" ];
  };
  sops.secrets.mqtt-frigate-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [
      "mosquitto.service"
      "podman-frigate.service"
    ];
  };
  sops.secrets.mqtt-cam1-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" ];
  };
  sops.secrets.mqtt-cam2-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" ];
  };
  sops.secrets.mqtt-pan-v2-password = {
    sopsFile = ../../secrets/mqtt.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "mosquitto.service" ];
  };

  services.mosquitto = {
    enable = true;
    listeners = [
      {
        address = hostMeta.ip;
        port = 1883;
        users = {
          homeassistant = {
            passwordFile = config.sops.secrets.mqtt-home-assistant-password.path;
            acl = [ "readwrite #" ];
          };
          frigate = {
            passwordFile = config.sops.secrets.mqtt-frigate-password.path;
            acl = [ "readwrite frigate/#" ];
          };
          thingino_cam_1 = {
            passwordFile = config.sops.secrets.mqtt-cam1-password.path;
            acl = [
              "readwrite homeassistant/#"
              "readwrite cameras/#"
            ];
          };
          thingino_cam_2 = {
            passwordFile = config.sops.secrets.mqtt-cam2-password.path;
            acl = [
              "readwrite homeassistant/#"
              "readwrite cameras/#"
            ];
          };
          pan_v2_1 = {
            passwordFile = config.sops.secrets.mqtt-pan-v2-password.path;
            acl = [
              "readwrite homeassistant/#"
              "readwrite cameras/#"
            ];
          };
        };
        settings.allow_anonymous = false;
      }
    ];
  };
}
