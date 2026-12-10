{
  nixpkgs,
  lib,
  hosts,
  determinate,
  system,
}:
let
  # Creave an overlay to use Determinate's nix in nixos-rebuild-ng
  nixos-rebuild-ng-overlay = final: prev: {
    nixos-rebuild-ng = prev.nixos-rebuild-ng.override {
      # Swap the upstream 'nix' with the Determinate one
      nix = determinate.packages.${system}.default // {
        # Manually satisfy the version check
        version = "2.18";
      };
    };
  };

  pkgs = import nixpkgs {
    inherit system;
    overlays = [ nixos-rebuild-ng-overlay ];
  };

  # Address hosts by their LAN FQDN. Bare names only resolve through the
  # client's search domain, which is what breaks `task` on machines that do not
  # have `home` configured (or when the resolver's search list changes).
  # Override per host with `hosts.<name>.sshHost` if a host needs something
  # else, e.g. an out-of-band address.
  sshHost = name: hosts.${name}.sshHost or "${name}.home";

  mkAction = name: action: ''
    ${pkgs.nixos-rebuild-ng}/bin/nixos-rebuild \
      --flake .#${name} \
      --target-host ssh-ng://root@${sshHost name} \
      --build-host ssh-ng://root@${sshHost name} \
      --use-substitutes \
      ${action}
  '';

  mkCmd = name: mkAction name "{{.CLI_ARGS}}";

  sshOpts = "-o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new";
  sshTo = name: "ssh ${sshOpts} root@${sshHost name}";

  # A safe upgrade: install the generation for the next boot, reboot, wait for
  # the host to go down and come back, check that the booted generation is the
  # one the profile points at, then confirm the boot gate if the host has one.
  # Each step is a Taskfile command so the flow is visible with `task --list`.
  upgradeCmds = name: [
    (mkAction name "boot")
    {
      cmd = "${sshTo name} systemctl reboot";
      ignore_error = true;
    }
    "n=0; while ${sshTo name} true 2>/dev/null; do n=$((n+1)); [ $n -gt 60 ] && { echo 'still up after 120s'; exit 1; }; sleep 2; done"
    "n=0; until ${sshTo name} true 2>/dev/null; do n=$((n+1)); [ $n -gt 60 ] && { echo 'no ssh after 300s'; exit 1; }; sleep 5; done"
    ''
      test "$(${sshTo name} readlink -f /run/booted-system)" = "$(${sshTo name} readlink -f /nix/var/nix/profiles/system)"
    ''
    "${sshTo name} 'command -v nixos-boot-confirm > /dev/null 2>&1 && nixos-boot-confirm || true'"
  ];

  taggedHosts = lib.foldl' (
    acc: hostName:
    let
      hostTags = hosts.${hostName}.tags or [ ];
    in
    lib.foldl' (
      innerAcc: tag:
      innerAcc
      // {
        ${tag} = (innerAcc.${tag} or [ ]) ++ [ hostName ];
      }
    ) acc hostTags
  ) { } (lib.attrNames hosts);

  taskfile = {
    version = "3";
    output = "prefixed";
    tasks = {
      default = {
        desc = "Check flake";
        cmd = "nix flake check --no-build";
      };
      synth = {
        desc = "Synthesize K8s manifests with cdk8s";
        cmd = "cdk8s synth";
        sources = [ "k8s/**/*" ];
        generates = [ "dist/**/*.yaml" ];
      };
      deploy = {
        desc = "Deploy reef k8s cluster with kapp";
        sources = [ "dist/**/*" ];
        deps = [ "synth" ];
        cmd = "kapp app-group deploy -g cdk8s -d ./dist --yes";
      };
    }
    # Per host deploy and upgrade tasks
    // lib.mapAttrs (name: cfg: {
      desc = "Switch ${name} to the current configuration";
      cmds = [ (mkCmd name) ];
    }) hosts
    // lib.mapAttrs' (name: _: {
      name = "${name}:upgrade";
      value = {
        desc = "Install ${name} for the next boot, reboot it and confirm the boot";
        cmds = upgradeCmds name;
      };
    }) hosts
    # Per tag group tasks: switch in parallel is fine, upgrade is serial
    // lib.mapAttrs' (tag: hostNames: {
      name = "@${tag}";
      value = {
        desc = "Switch all ${tag} hosts in parallel";
        deps = hostNames;
      };
    }) taggedHosts
    // lib.mapAttrs' (tag: hostNames: {
      name = "@${tag}:upgrade";
      value = {
        desc = "Upgrade all ${tag} hosts one at a time";
        cmds = map (host: { task = "${host}:upgrade"; }) hostNames;
      };
    }) taggedHosts;
  };

  yamlFormat = pkgs.formats.yaml { };
  taskfileYaml = yamlFormat.generate "Taskfile.yml" taskfile;

  taskfilePackage = pkgs.writeShellApplication {
    name = "task";
    text = ''
      exec ${pkgs.go-task}/bin/task -d ./ --taskfile ${taskfileYaml} "$@"
    '';
  };

  taskfileApp = {
    type = "app";
    program = "${taskfilePackage}/bin/task";
    meta.description = "Task wrapper for repository automation commands";
  };
in
{
  packages = {
    default = taskfilePackage;
  };
  apps = {
    taskfile = taskfileApp;
  };
}
