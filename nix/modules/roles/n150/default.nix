{
  pkgs,
  lib,
  ...
}:
{
  imports = [
    ./disko.nix
  ];

  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 5;

    # Give every freshly installed generation three boot attempts. systemd-boot
    # decrements the counter in the entry name on each attempt and
    # systemd-bless-boot removes it once boot-complete.target is reached, so a
    # generation that never completes a boot is skipped for the previous one
    # without anyone touching a console.
    bootCounting.enable = true;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  # Headless nodes in another room: a failed boot should end in a reboot, not
  # in a wait for someone to show up, so the retired attempts actually happen.
  # panic= covers kernel panics, the watchdog covers a wedged userspace, and
  # reboot-on-error (on by default for counted entries) covers the loader.
  boot.kernelParams = [ "panic=10" ];
  systemd.settings.Manager.RuntimeWatchdogSec = "60s";

  hardware.ksm = {
    enable = true;
    sleep = 20;
  };

  hardware.firmware = with pkgs; [
    linux-firmware
    wireless-regdb
  ];

  # Modern Bluetooth configuration
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
    settings = {
      General = {
        Experimental = true;
        FastConnectable = true;
      };
      Policy = {
        AutoEnable = true;
      };
    };
  };

  services.thermald.enable = true;

  zramSwap = {
    enable = true;
    memoryPercent = 50;
    algorithm = "zstd";
    priority = 10;
  };

  # Enable SSD trimming for better disk performance and longevity
  services.fstrim = {
    enable = true;
    interval = "weekly";
  };

  environment.systemPackages =
    with pkgs;
    map lib.lowPrio [
      bluez
    ];
}
