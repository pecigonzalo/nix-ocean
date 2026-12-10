{ lib, pkgs, config, ... }:
let
  inherit (lib) mkOption types;
  nixCfg = config.ocean.nix;
in
{
  options.ocean.nix = {
    gcSchedule = mkOption {
      type = types.str;
      default = "weekly";
      description = "When to run `nix-collect-garbage`.";
      example = "daily";
    };

    gcOptions = mkOption {
      type = types.str;
      default = "--delete-older-than 30d";
      description = "Extra arguments for garbage collection.";
    };

    optimiseSchedule = mkOption {
      type = types.listOf types.str;
      default = [ "weekly" ];
      description = "When to run nix-store --optimise.";
      example = [ "daily" ];
    };
  };

  config = {
    # Do not pin the nixpkgs sources into /etc/nix/registry.json or NIX_PATH.
    # It is the default for flake-built systems, and it makes every generation
    # depend on a ~200MB nixpkgs source, which then has to be uploaded to the
    # host on every nixpkgs bump before it can build anything. `nix run
    # nixpkgs#…` on these hosts can fetch nixpkgs itself if it is ever needed.
    nixpkgs.flake = {
      setFlakeRegistry = false;
      setNixPath = false;
    };

    nix = {
      # Builds run on the host itself: the deploy tasks pass --build-host. Keep
      # them out of the scheduler class that Plex, Immich and the router services
      # compete in.
      daemonCPUSchedPolicy = "batch";

      settings = {
        # Optimize store automatically during rebuilds
        auto-optimise-store = true;

        # Enable flakes and new nix command
        experimental-features = [
          "nix-command"
          "flakes"
        ];

        # Build in sandbox for reproducibility
        sandbox = true;

        # Allow substitutes from cache
        substituters = [
          "https://cache.nixos.org"
        ];
        trusted-public-keys = [
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        ];

        # Optimize builds
        cores = 0; # Use all available cores
        max-jobs = "auto";

        # Keep build logs
        keep-build-log = true;
        log-lines = 20;

        # Warn about dirty Git trees
        warn-dirty = true;
      };

      # Automatic garbage collection
      gc = {
        automatic = true;
        dates = nixCfg.gcSchedule;
        options = nixCfg.gcOptions;
        # Only widens the window; the unit itself still runs at the default
        # weight, see the serviceConfig below.
        randomizedDelaySec = "45min";
      };

      # Optimize store weekly (deduplicate files)
      optimise = {
        automatic = true;
        dates = nixCfg.optimiseSchedule;
      };
    };

    # Unlinking store paths is IO heavy and CPU light. `--optimise` already runs
    # SCHED_IDLE and idle-class, but the class is inert unless the disk
    # scheduler is bfq, so the cgroup weight is the part that always applies.
    systemd.services = {
      nix-gc.serviceConfig = {
        CPUWeight = 50;
        IOWeight = 50;
      };
      nix-optimise.serviceConfig.IOWeight = 50;
    };

    # Allow unfree packages (useful for firmware, drivers)
    nixpkgs.config.allowUnfree = true;

    # Pin to a patched stable kernel series for copy.fail / CVE-2026-31431.
    boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_6_18;
  };
}
