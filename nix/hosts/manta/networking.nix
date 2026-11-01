{ config, ... }:
let
  # Flags `tailscale set` can apply to a running node, so they go in both lists.
  commonFlags = [
    "--advertise-exit-node"
    "--accept-dns=false"
  ];
  # Tags are only accepted at login: `tailscale set` cannot change them, so they
  # stay out of extraSetFlags.
  tagFlags = [ "--advertise-tags=tag:servers" ];
in
{
  systemd.network = {
    enable = true;
    networks = {
      "10-enp3s0" = {
        matchConfig.Name = "enp3s0";
        address = [
          "78.46.73.81/27"
          "2a01:4f8:120:4063::1/64"
        ];
        gateway = [
          "78.46.73.65"
          "fe80::1"
        ];
        dns = [
          "1.1.1.1"
          "8.8.8.8"
        ];
        linkConfig.RequiredForOnline = "routable";
      };
    };
  };
  networking = {
    nat = {
      enable = true;
      enableIPv6 = true;
      # Change this to the interface with upstream Internet access
      externalInterface = "enp3s0";
      internalInterfaces = [ "microvm" ];
    };
    useDHCP = false;
    search = [ "hydra-micro.ts.net" ];
    nameservers = [
      # Public DNS, not MagicDNS: as a tagged leaf this host cannot reach the
      # tailnet's nameserver, and tailscaled is told not to manage DNS at all.
      "1.1.1.1"
    ];
    firewall = {
      logRefusedConnections = false;
    };
  };

  services.openssh = {
    enable = true;
    ports = [ 22 ];
    openFirewall = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  # Tailscale
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "server";
    authKeyFile = config.age.secrets.tailscale.path;
    # Tagged identity so this host is not covered by the `src: <user>` grants
    # that give user-owned devices the whole tailnet. tag:servers has no grants,
    # so a compromise here cannot reach other devices; inbound is limited to
    # the svc:immich grant. Separate from tag:services, which is the identity
    # of the Service itself.
    extraSetFlags = commonFlags;
    extraUpFlags = commonFlags ++ tagFlags;
  };
}
