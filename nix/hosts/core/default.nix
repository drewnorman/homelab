{ pkgs, ... }:

{
  imports = [
    ../../modules/service-memory.nix

    # Infrastructure
    ./networking.nix
    ./storage.nix
    ./identity.nix
    ./ingress.nix

    # Portal and observability
    ./dashy.nix
    ./monitoring.nix
    ./logging.nix

    # Home automation and AI
    ./home-assistant.nix
    ./mqtt.nix
    ./frigate.nix
    ./voice.nix
    ./ai.nix

    # Media
    ./jellyfin.nix
    ./media.nix
    ./media-integrations.nix
    ./bazarr.nix
    ./qbittorrent.nix
  ];

  environment.systemPackages = with pkgs; [
    alsa-utils
    nfdump
    usbutils
  ];

  systemd.tmpfiles.rules = [
    "d /srv/homelab 0755 root root -"
    "d /srv/media 2775 root media -"
    "d /srv/media/movies 2775 root media -"
    "d /srv/media/tv 2775 root media -"
    "d /srv/storage 0755 root root -"
    "d /srv/storage/external 0755 root root -"
    "d /srv/downloads 2775 root media -"
    "d /srv/downloads/complete 2775 root media -"
    "d /srv/downloads/incomplete 2775 root media -"
    "d /var/lib/flaresolverr 0750 root root -"
    "d /var/lib/open-webui 0700 root root -"
    "d /var/lib/wyoming 0755 root root -"
    "d /var/lib/wyoming/openwakeword 0755 root root -"
    "d /var/lib/wyoming/openwakeword/custom 0755 root root -"
    "d /var/log/authelia 0750 authelia-main authelia-main -"
  ];

  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";
}
