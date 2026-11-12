{ config, lib, pkgs, ... }:

let
  cfg = config.gremlin.graphics;

  # Upstream gpu-unlock kernel module (Zagitta/gpu-unlock). Packaged in
  # nixpkgs since 2026-10: pinned to rev 7eb51b (v2.0.0) and NVIDIA 610.43.03
  # firmware assets — the coordination-round layout recipes.h expects. Built
  # against the SRIOV kernel and signed with kmodigest by the kernel build
  # (cmd_sign=kmodigest, STRIP->SIGN->XZ, so the signature survives fixup).
  gpuUnlock = config.boot.kernelPackages.gpu-unlock;
in
{
  options.gremlin.graphics.nvidia.unlock = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Load the gpu_unlock kernel module before the NVIDIA driver binds,
      unlocking the AD102 (RTX 4070 Ti SUPER) tensor-core cap.
    '';
  };

  config = lib.mkIf (cfg.nvidia.enable && cfg.nvidia.unlock) {
    # Pre-driver hardware unlock: must be in the initrd (stage 1) so it loads
    # before nvidia (stage 2: modules-load.d + udev autoload at 0000:01:00.0).
    # Mirrors the upstream dracut/mkinitcpio guidance.
    boot.initrd.kernelModules = [ "gpu_unlock" ];
    boot.initrd.availableKernelModules = [ "gpu_unlock" ];

    # The module derivation (gpu_unlock.ko + its kmodigest .cer sidecar, in
    # the standard updates/ layout).
    boot.extraModulePackages = [ gpuUnlock ];

    # The 16 coordination-round firmware blobs the module declares via
    # MODULE_FIRMWARE (AD102 uses gsp_ga10x.bin, gsp_boot_ad102.bin,
    # gsp_boot_desc_ad102.bin, booter_load_ad102.bin; the rest are the other
    # Ampere families). makeModulesClosure copies every declared name into
    # the initrd (~109 MB uncompressed, accepted for the initrd bloat).
    hardware.firmware = [ gpuUnlock.firmware ];

    # Without a value, the module is a no-op even when loaded.
    boot.kernelParams = [ "gpu_unlock.targets=all" ];
  };
}
