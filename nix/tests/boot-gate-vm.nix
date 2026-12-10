# Test-only NixOS system for the boot gate and boot counting. Built as a UEFI
# VM with systemd-boot so the whole path (loader counters, bless-boot, gate
# reboot, fallback) can be exercised without touching a physical node.
#
# Build on an x86_64-linux machine:
#   nix build .#boot-gate-vm
#   ./result/bin/run-boot-gate-vm
#
# The image gets two entries that share one kernel and initrd: the normal one,
# and a copy with `gate-fail` on the kernel command line. The gate refuses to
# pass when that flag is present, so the copy burns its three tries, is marked
# bad, and the loader falls back to the normal entry, which then gets blessed.
{ config, pkgs, ... }:
{
  imports = [ ../modules/common/boot-gate.nix ];

  nixpkgs.hostPlatform = "x86_64-linux";
  system.stateVersion = "26.11";

  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 5;
    bootCounting.enable = true;

    # Add a second entry for the same generation with the gate forced to fail,
    # and make it the preferred one so it is attempted first.
    extraInstallCommands = ''
      entry=$(ls -1 /boot/loader/entries/nixos-*+3.conf | head -n1)
      base=$(basename "$entry" .conf | sed 's/+3$//')
      cp "$entry" "/boot/loader/entries/$base-gate-fail+3.conf"
      sed -i 's|^options |options gate-fail |' "/boot/loader/entries/$base-gate-fail+3.conf"
      sed -i "s|^preferred .*|preferred $base-gate-fail.conf|" /boot/loader/loader.conf

      # The image build does not run switch-to-configuration, so NIXOS_ACTION is
      # unset and the module does not create the marker. This image is the first
      # boot of a generation, which is exactly what the gate is for.
      ${pkgs.coreutils}/bin/install -m 0644 /dev/null /boot/nixos-boot-confirm-pending
    '';
  };
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.timeout = 5;
  boot.kernelParams = [
    "panic=10"
    "console=ttyS0,115200n8"
  ];

  virtualisation = {
    graphics = false;
    memorySize = 1024;
  };

  ocean.bootGate = {
    enable = true;
    checksTimeout = 10;
    confirm = true;
    confirmTimeout = 120;
    checks = ''
      ! grep -q gate-fail /proc/cmdline
    '';
  };

  # Stand-in for the operator: on the good entry, run the confirmation command
  # the way an ssh session would. The gate-fail entry never gets confirmed, so
  # it exercises the timeout and the fallback.
  systemd.services.test-confirm = {
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    path = [ pkgs.coreutils ];
    script = ''
      if grep -q gate-fail /proc/cmdline; then
        exit 0
      fi
      sleep 15
      /run/current-system/sw/bin/nixos-boot-confirm
    '';
  };

  # Print what happened on every boot, on the serial console, so the test log
  # contains the entry state without needing to log in.
  systemd.services.boot-report = {
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    path = [ pkgs.coreutils ];
    script = ''
      sleep 20
      {
        echo "=== boot report: $(cat /proc/cmdline) ==="
        ls /boot/loader/entries
        cat /boot/loader/loader.conf
        ${config.systemd.package}/lib/systemd/systemd-bless-boot status
        echo "=== end boot report ==="
      } > /dev/console
    '';
  };
}
