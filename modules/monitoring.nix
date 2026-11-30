{ config, lib, pkgs, ... }:
let
  parser = pkgs.writeScript "intel-gpu-stats-parser" (builtins.readFile ../scripts/intel-gpu-stats-parser.py);
  intel-gpu-stats = pkgs.writeShellScript "intel-gpu-stats" ''
    ${pkgs.intel-gpu-tools}/bin/intel_gpu_top -d pci:slot=0000:00:02.0 -J -s 1000 2>/dev/null | ${pkgs.python3}/bin/python3 ${parser}
  '';
in
{
  environment.systemPackages = [ pkgs.intel-gpu-tools ];

  users.users.telegraf.extraGroups = [ "video" ];

  systemd.services.telegraf.serviceConfig.AmbientCapabilities = [ "CAP_PERFMON" ];
  systemd.services.telegraf.serviceConfig.CapabilityBoundingSet = [ "CAP_PERFMON" ];

  # The APC USB UPS is attached to gremlin-1. Expose its NUT readings for
  # Prometheus without duplicating the physical device on the other nodes.
  services.prometheus.exporters.nut = lib.mkIf (config.networking.hostName == "gremlin-1") {
    enable = true;
    port = 9995;
    nutServer = "127.0.0.1";
    nutVariables = [
      "battery.charge"
      "battery.runtime"
      "battery.voltage"
      "battery.voltage.nominal"
      "input.voltage"
      "input.voltage.nominal"
      "ups.load"
      "ups.status"
    ];
    extraFlags = [
      "--web.telemetry-path=/metrics"
      "--web.exporter-telemetry-path=/exporter_metrics"
    ];
  };

  services.telegraf = {
    enable = true;
    environmentFiles = [ "/etc/nixos/.config/PasswordFiles/influx.env" ];
    extraConfig = {
      inputs.exec = {
        commands = [ "${intel-gpu-stats}" ];
        interval = "10s";
        timeout = "10s";
        data_format = "influx";
      };

      outputs.influxdb_v2 = {
        urls = [ "http://10.1.1.12:8086" ];
        # Explicit timeout so a transient LoadBalancer/pod blip fails fast and
        # retries on the next flush instead of stalling the agent.
        timeout = "15s";
        organization = "celestium.life";
        bucket = "influx";
        token = "\${INFLUX_TOKEN}";
      };
    };
  };
}
