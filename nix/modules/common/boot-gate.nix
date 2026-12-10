# A gate in front of boot-complete.target. On the first boot of a generation it
# runs the caller's checks, and then, when `confirm` is set, waits for someone
# to run `nixos-boot-confirm`. Until that happens boot-complete.target is not
# reached, so systemd-bless-boot does not mark the generation good. If nobody
# confirms within the window, the generation is marked bad and the machine
# reboots, which makes systemd-boot fall back to the last working generation.
#
# On a headless gateway this is the difference between "booted, cannot be
# reached, gone" and "booted, nobody could get in, back on the old one".
{ config, lib, pkgs, ... }:
let
  cfg = config.ocean.bootGate;

  blessBoot = "${config.systemd.package}/lib/systemd/systemd-bless-boot";
  esp = config.boot.loader.efi.efiSysMountPoint;

  # Only a generation installed for the next boot needs confirmation. A `switch`
  # already activated and the running system is the new one, so it must not ask
  # for confirmation on the next reboot (a power cut would silently roll it
  # back). The installer knows the action, so it leaves a marker on the ESP.
  pendingMarker = "${esp}/nixos-boot-confirm-pending";

  # The state machine lives in a writeShellApplication so it gets shellcheck at
  # build time and `set -euo pipefail`, instead of an unchecked unit script.
  gate = pkgs.writeShellApplication {
    name = "boot-gate";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      gnugrep
      iproute2
      systemd
    ];
    text = ''
      fail() {
        echo "boot gate: $*" >&2
        ${lib.optionalString cfg.rebootOnFailure ''
          # Mark the generation bad so the loader skips it on the next boot.
          # The reboot itself is FailureAction=reboot on the unit.
          ${blessBoot} bad || true
        ''}
        exit 1
      }

      ${lib.optionalString (cfg.checks != "") ''
        deadline=$(( $(date +%s) + ${toString cfg.checksTimeout} ))
        while :; do
          if (
            set -e
            ${cfg.checks}
          ); then
            echo "boot gate: checks passed"
            break
          fi
          if [ "$(date +%s)" -ge "$deadline" ]; then
            fail "checks did not pass within ${toString cfg.checksTimeout}s"
          fi
          sleep 2
        done
      ''}

      ${lib.optionalString cfg.confirm ''
        if [ -e ${pendingMarker} ]; then
          echo "boot gate: waiting for nixos-boot-confirm (${toString cfg.confirmTimeout}s)"
          deadline=$(( $(date +%s) + ${toString cfg.confirmTimeout} ))
          while :; do
            if [ -e /run/boot-confirm ]; then
              echo "boot gate: confirmed"
              break
            fi
            if [ "$(date +%s)" -ge "$deadline" ]; then
              fail "not confirmed within ${toString cfg.confirmTimeout}s"
            fi
            sleep 2
          done
        fi
      ''}

      exit 0
    '';
  };
in
{
  options.ocean.bootGate = {
    enable = lib.mkEnableOption "a boot-complete gate that checks the host is functional";

    checks = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = ''
        Shell commands that must all succeed before the gate waits for
        confirmation. They run after multi-user and are retried until
        `checksTimeout` expires. Every command must bound its own runtime
        (for example `ping -W2`, `dig +time=2`); a check that hangs is killed
        by the unit timeout and reboots the machine via the failure action.
      '';
    };

    checksTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 120;
      description = "How long to keep retrying the checks before marking the generation bad.";
    };

    confirm = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Wait for `nixos-boot-confirm` before the boot counts as successful.
        A generation that is never confirmed is marked bad and the machine
        reboots into the previous one.
      '';
    };

    confirmTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 600;
      description = "How long to wait for `nixos-boot-confirm` before marking the generation bad.";
    };

    rebootOnFailure = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Mark the generation bad and reboot when the checks or the confirmation
        never arrive. Combined with boot counting this is what makes the
        previous generation come back.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.checks != "" || cfg.confirm;
        message = "ocean.bootGate needs either checks or confirm to be useful";
      }
    ];

    systemd.services.boot-gate = {
      description = "Check that the host is functional before the boot is blessed";

      requiredBy = [ "boot-complete.target" ];
      before = [ "boot-complete.target" ];

      # Backstop for a script error or a killed unit: the reboot still happens,
      # the entry just is not marked bad, so it takes the normal three tries.
      unitConfig.FailureAction = lib.mkIf cfg.rebootOnFailure "reboot";

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        TimeoutStartSec = cfg.checksTimeout + (if cfg.confirm then cfg.confirmTimeout else 0) + 60;
        ExecStart = "${gate}/bin/boot-gate";

        # Keep the gate visible on the console: on a router the serial or
        # physical console is the only place a failed boot is explained.
        StandardOutput = "journal+console";
        StandardError = "journal+console";
      };
    };

    environment.systemPackages = lib.optional cfg.confirm (
      pkgs.writeShellApplication {
        name = "nixos-boot-confirm";
        text = ''
          if [ -e /run/boot-confirm ]; then
            echo "boot already confirmed"
            exit 0
          fi
          install -m 0600 /dev/null /run/boot-confirm
          echo "boot confirmed: this generation will be blessed"
        '';
      }
    );

    # The systemd-boot installer runs with NIXOS_ACTION set, so it can mark a
    # generation installed for the next boot and clear the marker for switch.
    # With no action (image builds) it leaves the marker alone.
    boot.loader.systemd-boot.extraInstallCommands = lib.optionalString cfg.confirm ''
      if [ "''${NIXOS_ACTION:-}" = boot ]; then
        ${pkgs.coreutils}/bin/install -m 0644 /dev/null ${pendingMarker}
      elif [ -n "''${NIXOS_ACTION:-}" ]; then
        ${pkgs.coreutils}/bin/rm -f ${pendingMarker}
      fi
    '';
  };
}
