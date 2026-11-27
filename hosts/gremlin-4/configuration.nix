{ config, pkgs, systemHostname, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./arcforge-slice.nix
    ./arcforge-rerank-slice.nix
    # ArcForge host-native audio (STT/TTS) on the Arc GPU, ports 10300/10200.
    ./arcforge-audio-slice.nix
  ];

  boot = {
    kernelParams = [ "i915.request_timeout_ms=30000" ];
  };

  # System-specific networking (assuming next IP in sequence)
  networking.hostName = systemHostname;
  systemd.network = {
    networks = {
      "40-bond0" = {
        matchConfig.Name = "bond0";
        linkConfig = {
          RequiredForOnline = "routable";
        };
        address = [ "10.1.1.15/24" ];  # Next IP in sequence
        gateway = [ "10.1.1.1" ];
      };
    };
  };
}
