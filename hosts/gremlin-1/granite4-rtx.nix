{ inputs, pkgs, lib, resetMode ? false, ... }:
# Granite 4.2 8B API (GPU engine, RTX 4070 Ti SUPER) on gremlin-1. It replaces
# the old exo distributed cluster + ada-inference llama.cpp server. The NixOS
# module and packages come from the `granite4` flake input
# (github:celesrenata/granite-4-rtx-4070-ti-super).
let
  granite4 = inputs.granite4;
  system = pkgs.stdenv.hostPlatform.system;
in
{
  imports = [ granite4.nixosModules.granite4Rtx ];

  config = lib.mkMerge [
  {
    # Open the API port on the LAN (the shared modules/networking.nix
    # firewall applies to every gremlin, so it is scoped here).
    networking.firewall.allowedTCPPorts = [
      2701    # granite4-rtx chat-completions API (GPU engine, EAGLE r12 head)
    ];
  }

  # Not in the reset configuration (gremlin-1-reset).
  (lib.mkIf (!resetMode) {
    # The engine package ships the granite4-checkpoint CLI (verify + FP8
    # export) on the box for ops work. engine-cuda: every nixos-rebuild
    # re-compiles the full sm_89 CUDA build (kernels, granite4-kernel-test,
    # granite4-kernel-bench) and runs the non-GPU ctest suites; the GPU-only
    # kernels_device run is a one-command re-verification:
    #   granite4-kernel-test / granite4-kernel-bench  (box PATH)
    environment.systemPackages = [
      granite4.packages.${system}.engine
      granite4.packages.${system}.engine-cuda
    ];

    # GPU serving: every start runs the parity gate on the GPU (teacher-forced
    # vs the shipped transformers reference); a pass enables chat completions
    # through one resident engine process.
    services.granite4-rtx = {
      enable = true;
      package = granite4.packages.${system}.api;
      enginePackage = granite4.packages.${system}.engine-cuda;
      checkpoint = "/opt/granite4-rtx-4070-ti-super/ckpt";
      listenAddress = "0.0.0.0";
      listenPort = 2701;

      # Speed / concurrency / KV pool balance, measured on this card
      # (granite4 docs/deployment.md, "Serve config balance", 2026-11-09):
      # three 64K slots on an oversubscribed 120K int4 pool. Peak 15954 of
      # 16376 MiB (below the old 2 x 64K / 128K config's 16016), two ~55K
      # agents stay resident at once plus a third slot for a sub-agent or
      # chat (+38% aggregate tok/s), same single-stream speed and prefill.
      # When the pool runs short an idle slot's cache is evicted (it
      # re-prefills next turn) and a request waits while running requests
      # hold the pages it needs.
      kv4 = true;              # int4 KV: 2x the positions of KV8, same long-context decode
      maxContext = 65536;      # positions (prompt + completion) per request
      sessions = 3;
      kvPoolTokens = 122880;   # < 3 x 65536: oversubscribed on purpose

      # Speculative decoding: EAGLE r12 head. Tree drafting uses its tuned
      # trees (k 4 and 5 measured identical). int4 draft KV: ~1% accept rate,
      # needed for the VRAM headroom at this pool size.
      eagle = {
        head = "/opt/granite4-rtx-4070-ti-super/eagle/heads/r12.safetensors";
        k = 4;
        draftKv = 4;
      };
    };
  })
  ];
}
