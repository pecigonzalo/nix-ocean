# Test-only NixOS system with BIOS + GRUB, to exercise the grub rollback path
# of ocean.bootGate: a generation installed for the next boot that is never
# confirmed must come back to the generation that was running when it was
# installed, without boot counting.
#
# Build on an x86_64-linux machine:
#   nix build .#boot-gate-vm-grub
#   ./result/bin/run-*-vm
{ config, pkgs, ... }:
{
  imports = [ ../modules/common/boot-gate.nix ];

  nixpkgs.hostPlatform = "x86_64-linux";
  system.stateVersion = "26.11";

  boot.loader.grub = {
    enable = true;
    devices = [ "/dev/vda" ];
  };
  boot.kernelParams = [
    "console=ttyS0,115200n8"
    "panic=10"
  ];

  virtualisation = {
    graphics = false;
    memorySize = 1024;
  };

  ocean.bootGate = {
    enable = true;
    confirm = true;
    confirmTimeout = 15;
  };

  # First boot: simulate a `boot` install (new profile generation, grub
  # reinstalled, marker written with the running generation) and reboot without
  # confirming. Second boot: the gate rolls back. Third boot: report.
  systemd.services.test-grub = {
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    path = [
      pkgs.coreutils
      pkgs.systemd
      pkgs.nix
    ];
    script = ''
      if [ -e /var/lib/test-grub-setup ]; then
        # The boot after the simulated install: let the gate decide, it will
        # roll back and reboot because nobody confirms.
        if [ -e /boot/nixos-boot-confirm-pending ]; then
          exit 0
        fi
        {
          echo "=== grub test report ==="
          echo "cmdline: $(cat /proc/cmdline)"
          echo "profile: $(readlink -f /nix/var/nix/profiles/system)"
          ${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system --list-generations | tail -3
          if [ -e /boot/nixos-boot-confirm-pending ]; then
            echo "marker: present"
          else
            echo "marker: absent"
          fi
          journalctl -b -1 -u boot-gate --no-pager -o cat | tail -8
          echo "=== end report ==="
        } > /dev/console
        sleep 2
        systemctl poweroff
        exit 0
      fi

      # Simulate a `boot` install: a second profile generation pointing at the
      # same generation (a different toplevel is not available in the image),
      # then reinstall grub, which writes the marker from this boot's
      # generation.
      install -m0644 /dev/null /var/lib/test-grub-setup
      actual=$(readlink -f /run/current-system)
      ln -sfn "$actual" /nix/var/nix/profiles/system-2-link
      ln -sfn system-2-link /nix/var/nix/profiles/system
      NIXOS_ACTION=boot /run/current-system/bin/switch-to-configuration boot
      systemctl reboot
    '';
  };
}
