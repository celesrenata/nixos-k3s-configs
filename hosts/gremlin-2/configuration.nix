{ config, pkgs, systemHostname, ... }:

{
  imports = [
    ./arcforge-slice.nix
    ./arcforge-rerank-slice.nix
    # ArcForge host-native audio (STT/TTS) on the Arc GPU, ports 10300/10200.
    ./arcforge-audio-slice.nix
    ./hardware-configuration.nix
  ];

  # System-specific networking
  networking.hostName = systemHostname;
  systemd.network = {
    networks = {
      "40-bond0" = {
        matchConfig.Name = "bond0";
        linkConfig = {
          RequiredForOnline = "routable";
        };
        address = [ "10.1.1.13/24" ];
        gateway = [ "10.1.1.1" ];
      };
    };
  };
}
