# NixOS configuration for the "manta" host
# manta: Personal server hosted in Hetzner
# hardware: Intel i7-3770, 32GB, 4x6TB HDD
{
  pkgs,
  secrets,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ./networking.nix
    ./monitoring.nix
    ./users
    ./docker
    ./performance.nix
    ../../modules/common/base.nix
    ../../modules/common/performance.nix
    ../../modules/common/users.nix
    ../../modules/common/server-tools.nix
  ];

  networking.hostName = "manta";

  fileSystems."/" = {
    device = "/dev/disk/by-uuid/e3d3f7e9-f687-4bf3-a272-fc64bf7835b2";
    fsType = "ext4";
  };

  fileSystems."/data" = {
    device = "/dev/disk/by-uuid/72099223-8129-47b2-b56f-7e8ed76f6024";
    fsType = "ext4";
  };

  age.secrets.authelia-jwt-secret.file = "${secrets}/authelia-jwt-secret.age";
  age.secrets.authelia-storage-key.file = "${secrets}/authelia-storage-key.age";
  age.secrets.authelia-users.file = "${secrets}/authelia-users.age";
  age.secrets.ghost-db-password.file = "${secrets}/ghost-db-password.age";
  age.secrets.grafana-logs-token.file = "${secrets}/grafana-logs-token.age";
  age.secrets.grafana-prometheus-token.file = "${secrets}/grafana-prometheus-token.age";
  age.secrets.grafana-prometheus-token.owner = "prometheus";
  age.secrets.immich-db-password.file = "${secrets}/immich-db-password.age";
  age.secrets.plex-claim.file = "${secrets}/plex-claim.age";
  age.secrets.side-a-env.file = "${secrets}/side-a-env.age";
  age.secrets.side-a-ghcr-token.file = "${secrets}/side-a-ghcr-token.age";
  age.secrets.tailscale-proxy.file = "${secrets}/tailscale-proxy.age";
  age.secrets.tailscale.file = "${secrets}/tailscale.age";
  age.secrets.wealthfolio.file = "${secrets}/wealthfolio.age";
  age.secrets.wordpress-db-password.file = "${secrets}/wordpress-db-password.age";

  boot = {
    swraid.enable = true;
    loader = {
      systemd-boot.enable = false;
      efi.canTouchEfiVariables = false;
      grub = {
        enable = true;
        efiSupport = false;
        devices = [
          "/dev/sda"
          "/dev/sdb"
          "/dev/sdc"
          "/dev/sdd"
        ];
      };
    };
    initrd.kernelModules = [ "i915" ];
    binfmt.emulatedSystems = [ "aarch64-linux" ];
    swraid.mdadmConf = ''
      HOMEHOST <ignore>
      MAILADDR root
    '';
    tmp = {
      cleanOnBoot = true;
      useTmpfs = true;
    };
  };

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-vaapi-driver
      libvdpau-va-gl
      intel-media-driver
    ];
  };
  environment.variables.VDPAU_DRIVER = "va_gl";

  ocean = {
    nix = {
      gcSchedule = "12:50";
      gcOptions = "--delete-older-than 15d";
      optimiseSchedule = [ "12:20" ];
    };

    # A generation installed for the next boot only stays once we can ssh in
    # and confirm it; otherwise the previous generation comes back. grub has no
    # boot counting, so the gate undoes the boot by reinstalling the generation
    # that was running when the new one was installed.
    bootGate = {
      enable = true;
      confirm = true;
      checksTimeout = 60;
      confirmTimeout = 600;
      checks = ''
        ip -4 -o addr | grep -q "78.46.73.81/"
        systemctl is-active --quiet sshd
      '';
    };
  };

  environment.systemPackages = with pkgs; [
    sshuttle
    procs
    gping
    rdfind
  ];

  programs.fish.enable = true;

  # State version
  system.stateVersion = "25.05";
}
