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
      2701    # granite4-rtx chat-completions API (GPU engine, EAGLE r15long head)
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
      # three 64K slots on an oversubscribed pool; two ~55K agents stay
      # resident at once plus a third slot for a sub-agent or chat. When the
      # pool runs short an idle slot's cache is evicted (it re-prefills next
      # turn) and a request waits while running requests hold the pages it
      # needs.
      #
      # 2026-11-09: KV format K5:V4 (kv5) instead of int4 (kv4). The int4 K
      # cache carried almost all of int4's quantization damage (it flipped the
      # top token on ~15% of positions in the reference-model study); K5:V4
      # recovers int8-class output quality for 47.5 vs 42.5 KiB/position. The
      # pool is 114688 positions (1792 pages) instead of 122880: two concurrent
      # 54.9K-token agents both stay resident (resubmission 0.7 s vs ~58 s),
      # peak 15999 of 16376 MiB. Evidence: granite4 docs/kv-k5v4.md.
      # Roll back: services.granite4-rtx.kv4 = true; kvPoolTokens = 122880;
      # (or `nixos-rebuild switch --rollback`).
      kv5 = true;
      maxContext = 65536;      # P6 stage 4 (was 147456): shipped reader shape, 3 sessions x 64K
      sessions = 3;
      kvPoolTokens = 139264;   # P6 stage 4 (was 147456): shipped reader shape pool; reserve >= 512 MiB at the worst workload is checked at activation

      # Speculative decoding: EAGLE r15long head (r12 + long-context records, 96d3459). Tree drafting uses its tuned
      # trees (k 4 and 5 measured identical). int4 draft KV: ~1% accept rate,
      # needed for the VRAM headroom at this pool size.
      eagle = {
        head = "/opt/granite4-rtx-4070-ti-super/eagle/heads/r15long.safetensors";  # rollback: r12.safetensors
        k = 4;
        draftKv = 4;
      };
      # P6 stage 4 (2026-11-30): engine flag stack of the shipped reader shape (granite4 docs/p6.md,
      # docs/p6-results/staging). Prefix cache stays ON: G4_FORCE_REPREFILL is not set here.
      # Cache-off is one line: add G4_FORCE_REPREFILL = "1"; below. Roll back to the pre-P6 shape: nixos-rebuild switch --rollback (gen 810).
      extraEnvironment = {
        G4_ATTN_SPLIT_TPS = "9";
        G4_REQUIRE_PREFILL_SCRATCH = "1";
        G4_SELFCHECK_PREFILL = "1";
        G4_MIN_RESERVE_MIB = "256";
        G4_PREFILL_ATTN_VEC = "1";
        G4_PREFILL_GEMM_BM = "128";
        G4_PREFILL_ALIAS = "1";
      };
    };
  })
  ];
}
