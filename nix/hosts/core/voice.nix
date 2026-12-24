{ lib, ... }:

let
  piperVoice = "en_US-joe-medium";
in
{
  services.wyoming.faster-whisper.servers.house = {
    enable = true;
    uri = "tcp://127.0.0.1:10300";
    model = "tiny-int8";
    language = "en";
  };

  services.wyoming.piper.servers.house = {
    enable = true;
    uri = "tcp://127.0.0.1:10200";
    voice = piperVoice;
  };

  services.wyoming.openwakeword = {
    enable = true;
    uri = "tcp://127.0.0.1:10400";
    customModelsDirectories = [ "/var/lib/wyoming/openwakeword/custom" ];
    threshold = 0.5;
    triggerLevel = 1;
  };

  services.wyoming.satellite = {
    enable = true;
    user = "wyoming";
    group = "wyoming";
    uri = "tcp://127.0.0.1:10700";
    name = "House USB Mic";
    area = "Office";
    microphone.command = "arecord -D default -r 16000 -c 1 -f S16_LE -t raw";
    sound.command = "aplay -D default -r 22050 -c 1 -f S16_LE -t raw";
    extraArgs = [
      "--wake-uri"
      "tcp://127.0.0.1:10400"
      "--wake-word-name"
      "hey_rudy"
    ];
  };
  users.users.wyoming = {
    isSystemUser = true;
    group = "wyoming";
    extraGroups = [ "audio" ];
  };
  users.groups.wyoming = { };
  systemd.services.wyoming-satellite = {
    unitConfig.ConditionPathExistsGlob = "/dev/snd/pcmC*D*c";
    serviceConfig = {
      PrivateDevices = lib.mkForce false;
      DevicePolicy = lib.mkForce "auto";
      DeviceAllow = lib.mkForce [ "/dev/snd/* rw" ];
    };
  };
  systemd.paths.wyoming-satellite-usb-audio = {
    description = "Start Wyoming satellite when a USB audio capture device appears";
    wantedBy = [ "multi-user.target" ];
    pathConfig = {
      PathExistsGlob = "/dev/snd/pcmC*D*c";
      Unit = "wyoming-satellite.service";
    };
  };
}
