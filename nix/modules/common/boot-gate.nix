# A gate in front of the boot being considered successful. On the first boot
# of a generation it runs the caller's checks and then waits for someone to run
# `nixos-boot-confirm`. If nobody confirms within the window, the boot is undone:
#
# - systemd-boot: the entry is marked bad with systemd-bless-boot and the
#   machine reboots; boot counting then skips it for the previous generation.
# - grub: the profile is switched back to the generation that was running when
#   the new one was installed, its bootloader config is installed again and the
#   machine reboots. No counting is involved, so nothing can loop: if that
#   rollback cannot be done, the system is left up for the console.
#
# Everything else (checks, the marker, the confirm window and the
# `nixos-boot-confirm` command) is shared between the two loaders.
{ config, lib, pkgs, ... }:
let
  cfg = config.ocean.bootGate;

  bootPath =
    if cfg.revert == "systemd-boot" then config.boot.loader.efi.efiSysMountPoint else "/boot";
  pendingMarker = "${bootPath}/nixos-boot-confirm-pending";

  blessBoot = "${config.systemd.package}/lib/systemd/systemd-bless-boot";

  # Installer hook. A generation installed for the next boot (`boot`) needs
  # confirmation; a `switch` was already activated, so it clears the marker.
  # The running generation is recorded so grub can come back to it.
  markerHook = ''
    prev=$(${pkgs.coreutils}/bin/readlink -f /run/booted-system)
    prev_gen=""
    for link in /nix/var/nix/profiles/system-*-link; do
      if [ "$(${pkgs.coreutils}/bin/readlink -f "$link")" = "$prev" ]; then
        prev_gen=$(${pkgs.coreutils}/bin/basename "$link")
        prev_gen=''${prev_gen#system-}
        prev_gen=''${prev_gen%-link}
        break
      fi
    done
    if [ "''${NIXOS_ACTION:-}" = boot ] && [ -n "$prev_gen" ]; then
      printf 'prev_gen=%s\nprev_toplevel=%s\n' "$prev_gen" "$prev" > ${pendingMarker}
    elif [ -n "''${NIXOS_ACTION:-}" ]; then
      ${pkgs.coreutils}/bin/rm -f ${pendingMarker}
    fi
  '';

  revert =
    if cfg.revert == "systemd-boot" then
      lib.optionalString cfg.rebootOnFailure ''
        echo "boot gate: marking this generation bad" >&2
        ${blessBoot} bad || true
      ''
    else ''
      prev_gen=""
      prev_toplevel=""
      if [ -e ${pendingMarker} ]; then
        while IFS='=' read -r key value; do
          case "$key" in
            prev_gen) prev_gen="$value" ;;
            prev_toplevel) prev_toplevel="$value" ;;
          esac
        done < ${pendingMarker}
      fi
      if [ -z "$prev_gen" ] || [ ! -x "$prev_toplevel/bin/switch-to-configuration" ]; then
        echo "boot gate: no previous generation recorded, leaving the system up for the console" >&2
      else
        echo "boot gate: rolling back to generation $prev_gen" >&2
        ${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system --switch-generation "$prev_gen"
        "$prev_toplevel/bin/switch-to-configuration" boot
        ${pkgs.coreutils}/bin/rm -f ${pendingMarker}
        systemctl reboot
      fi
    '';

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
      ${lib.optionalString (cfg.revert == "grub") ''
        # grub has no boot counting, so the unit runs on every boot. It only
        # has something to do when an install left a marker. Normal boots must
        # never be undone because of a transient check failure.
        if [ ! -e ${pendingMarker} ]; then
          exit 0
        fi
      ''}

      fail() {
        echo "boot gate: $*" >&2
        ${revert}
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
              ${pkgs.coreutils}/bin/rm -f ${pendingMarker}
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
    enable = lib.mkEnableOption "a boot gate that checks the host is functional";

    revert = lib.mkOption {
      type = lib.types.enum [
        "systemd-boot"
        "grub"
      ];
      default =
        if config.boot.loader.systemd-boot.enable then
          "systemd-boot"
        else
          "grub";
      defaultText = lib.literalExpression ''
        "systemd-boot" when boot.loader.systemd-boot is enabled, "grub" otherwise
      '';
      description = "How an unconfirmed boot is undone.";
    };

    checks = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = ''
        Shell commands that must all succeed before the gate waits for
        confirmation. They run after multi-user and are retried until
        `checksTimeout` expires. Every command must bound its own runtime
        (for example `ping -W2`, `dig +time=2`); a check that hangs is killed
        by the unit timeout.
      '';
    };

    checksTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 120;
      description = "How long to keep retrying the checks before undoing the boot.";
    };

    confirm = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Wait for `nixos-boot-confirm` before the boot counts as successful.
        A generation installed with `boot` that is never confirmed is undone.
      '';
    };

    confirmTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 600;
      description = "How long to wait for `nixos-boot-confirm` before undoing the boot.";
    };

    rebootOnFailure = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Undo the boot when the checks or the confirmation never arrive. On
        systemd-boot this marks the generation bad and reboots; on grub it
        installs the previous generation and reboots.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.checks != "" || cfg.confirm;
        message = "ocean.bootGate needs either checks or confirm to be useful";
      }
      {
        assertion = cfg.revert == "systemd-boot" -> config.boot.loader.systemd-boot.enable;
        message = "ocean.bootGate.revert is systemd-boot but systemd-boot is not enabled";
      }
      {
        assertion = cfg.revert == "grub" -> config.boot.loader.grub.enable;
        message = "ocean.bootGate.revert is grub but grub is not enabled";
      }
    ];

    systemd.services.boot-gate = {
      description = "Check that the host is functional before the boot counts";

      # systemd-boot: only run while a counted entry is unblessed. grub has no
      # counting, so it runs on every boot and acts only when the marker exists.
      requiredBy = lib.mkIf (cfg.revert == "systemd-boot") [ "boot-complete.target" ];
      before = lib.mkIf (cfg.revert == "systemd-boot") [ "boot-complete.target" ];
      wantedBy = lib.mkIf (cfg.revert == "grub") [ "multi-user.target" ];

      # Backstop for a script error or a killed unit. Only meaningful where the
      # undo marks the entry bad; on grub the rollback decides whether to reboot
      # and a blind reboot could loop.
      unitConfig.FailureAction = lib.mkIf (cfg.rebootOnFailure && cfg.revert == "systemd-boot") "reboot";

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        TimeoutStartSec = cfg.checksTimeout + (if cfg.confirm then cfg.confirmTimeout else 0) + 60;
        ExecStart = "${gate}/bin/boot-gate";

        # Keep the gate visible on the console: on a headless host the serial or
        # physical console is the only place a failed boot is explained.
        StandardOutput = "journal+console";
        StandardError = "journal+console";
      };
    };

    boot.loader.systemd-boot.extraInstallCommands =
      lib.mkIf (cfg.confirm && cfg.revert == "systemd-boot") markerHook;
    boot.loader.grub.extraInstallCommands = lib.mkIf (cfg.confirm && cfg.revert == "grub") markerHook;

    environment.systemPackages = lib.optional cfg.confirm (
      pkgs.writeShellApplication {
        name = "nixos-boot-confirm";
        text = ''
          if [ -e /run/boot-confirm ]; then
            echo "boot already confirmed"
            exit 0
          fi
          install -m 0600 /dev/null /run/boot-confirm
          echo "boot confirmed: this generation will be kept"
        '';
      }
    );
  };
}
