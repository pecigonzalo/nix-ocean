{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko.url = "github:nix-community/disko";
    flake-utils.url = "github:numtide/flake-utils";
    agenix.url = "github:ryantm/agenix";

    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/*";

    # Secrets repository (separate git repo)
    secrets = {
      url = "git+ssh://git@github.com/pecigonzalo/nix-ocean-secrets";
      flake = false; # Not a flake, just a directory of files
    };
  };

  outputs =
    {
      nixpkgs,
      nixpkgs-unstable,
      flake-utils,
      disko,
      agenix,
      home-manager,
      secrets,
      determinate,
      ...
    }:
    let
      lib = nixpkgs.lib;

      # Host definitions - single source of truth
      hosts = {
        # Router
        mako = {
          path = "mako";
          modules = [ disko.nixosModules.disko ];
          tags = [ "router" ];
        };

        # Cloud
        manta = {
          path = "manta";
          modules = [ home-manager.nixosModules.home-manager ];
          tags = [ "cloud" ];
          # Not on the LAN, so the <name>.home default does not apply.
          sshHost = "ssh.munin.xyz";
        };

        # Reef cluster nodes
        beta = {
          path = "reef/beta";
          modules = [ disko.nixosModules.disko ];
          tags = [ "reef" ];
        };
        guppy = {
          path = "reef/guppy";
          modules = [ disko.nixosModules.disko ];
          tags = [ "reef" ];
        };
        tetra = {
          path = "reef/tetra";
          modules = [ disko.nixosModules.disko ];
          tags = [ "reef" ];
        };

      };

      # Modules every host gets, plus its per-host modules and agenix
      hostModules =
        name: cfg:
        (cfg.modules or [ ])
        ++ [
          ./nix/hosts/${cfg.path}
          # Make agenix module and secrets available to all hosts
          agenix.nixosModules.default
        ];

      # Build a NixOS system configuration
      mkHost =
        name: cfg:
        let
          hostSystem = cfg.system or "x86_64-linux";
          pkgs-unstable = import nixpkgs-unstable {
            system = hostSystem;
            config.allowUnfree = true;
          };
        in
        lib.nixosSystem {
          system = hostSystem;
          specialArgs = {
            inherit pkgs-unstable;
            inherit agenix;
            inherit secrets;
          };
          modules = hostModules name cfg;
        };

      tasks = import ./nix/lib/tasks.nix;
    in
    {
      # Generate NixOS configurations for all hosts
      nixosConfigurations = nixpkgs.lib.mapAttrs mkHost hosts;
    }
    // (flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        tasksForSystem = tasks {
          inherit
            nixpkgs
            lib
            hosts
            determinate
            system
            ;
        };
      in
      {
        packages =
          tasksForSystem.packages
          // lib.optionalAttrs (system == "x86_64-linux") {
            # Test-only UEFI VM for boot counting and the boot gate.
            boot-gate-vm =
              (lib.nixosSystem {
                system = "x86_64-linux";
                modules = [
                  ./nix/tests/boot-gate-vm.nix
                  "${nixpkgs}/nixos/modules/virtualisation/qemu-vm.nix"
                ];
              }).config.system.build.vmWithBootLoader;
            boot-gate-vm-grub =
              (lib.nixosSystem {
                system = "x86_64-linux";
                modules = [
                  ./nix/tests/boot-gate-vm-grub.nix
                  "${nixpkgs}/nixos/modules/virtualisation/qemu-vm.nix"
                ];
              }).config.system.build.vmWithBootLoader;
          };
        apps = tasksForSystem.apps;
        devShells = {
          default = pkgs.mkShellNoCC {
            packages =
              with pkgs;
              [
                bun
                kapp
                vtsls
              ]
              ++ [ tasksForSystem.packages.default ];
          };
        };
      }
    ));
}
