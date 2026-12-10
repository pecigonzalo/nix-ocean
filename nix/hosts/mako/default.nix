# NixOS configuration for the "mako" router device
# mako: Router and home server
# hardware: Intel N150, 12GB, 512GB SSD
{
  secrets,
  config,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/common/base.nix
    ../../modules/common/performance.nix
    ../../modules/common/server-tools.nix
    ../../modules/common/users.nix
    ../../modules/common/containers.nix
    ../../modules/roles/n150
    ../../modules/roles/router
  ];

  networking.hostName = "mako";

  # Agenix secrets from separate repository
  age.secrets = {
    tailscale.file = "${secrets}/tailscale.age";
    rclone-config.file = "${secrets}/rclone-config.age";
    restic-password.file = "${secrets}/restic-password.age";
  };

  # Router configuration
  router = {
    wan = {
      mac = "e0:51:d8:1c:37:41";
    };
    lan = {
      mac = "e0:51:d8:1c:37:42";
      address = "192.168.127.254";
      prefixLength = 24;
    };
    tailscale = {
      authKeyFile = config.age.secrets.tailscale.path;
      routes = [ "192.168.127.0/24" ];
    };
    services = {
      dns = {
        enable = true;
        address = "192.168.127.5";
        address6 = "fd00:1000:1000:1::5";
        mdns.enable = true;
        dnsHosts = [
          {
            target = config.router.lan.address;
            name = "mako.home";
            # avahi-daemon already advertises mako.local for this address.
            mdns = false;
          }
          {
            target = config.router.services.backup.address;
            name = "sync.home";
          }
          {
            target = config.router.services.dns.address;
            name = "dns.home";
          }
          {
            target = config.router.services.dns.address;
            name = "dhcp.home";
          }
          {
            target = config.router.services.unifi.address;
            name = "control.home";
          }
          {
            target = config.router.services.home-assistant.address;
            name = "ha.home";
          }
          {
            target = config.router.services.thread.address;
            name = "thread.home";
            # The thread container's own avahi already answers thread.local.
            mdns = false;
          }
          {
            target = "192.168.127.10";
            name = "beta.home";
          }
          {
            target = "192.168.127.11";
            name = "guppy.home";
          }
          {
            target = "192.168.127.12";
            name = "tetra.home";
          }
          {
            target = "192.168.127.10";
            name = "k3s.home";
          }
          {
            target = "192.168.127.11";
            name = "k3s.home";
          }
          {
            target = "192.168.127.12";
            name = "k3s.home";
          }
          {
            target = "k3s.home";
            name = "*.k3s.local";
          }
        ];
      };
      dhcp = {
        enable = true;
        start = "192.168.127.100";
        end = "192.168.127.200";
        dhcpHosts = [
          {
            mac = "24:5A:4C:11:C5:1C";
            ip = "192.168.127.22";
            name = "ap-lite";
          }
          {
            mac = "78:8A:20:D9:69:1F";
            ip = "192.168.127.21";
            name = "ap-upstairs";
          }
          {
            mac = "6C:63:F8:4E:F0:C9";
            ip = "192.168.127.23";
            name = "ap-big-main";
          }
          {
            mac = "9C:05:D6:F4:E3:3E";
            ip = "192.168.127.20";
            name = "switch";
          }
          {
            mac = "4c:77:cb:e9:a9:76";
            ip = "192.168.127.30";
            name = "beta-wlan";
          }
          {
            mac = "4c:44:5b:89:2e:b1";
            ip = "192.168.127.31";
            name = "guppy-wlan";
          }
          {
            mac = "7c:50:79:23:d8:68";
            ip = "192.168.127.32";
            name = "tetra-wlan";
          }
          {
            mac = "EC:71:DB:D3:53:99";
            ip = "192.168.127.50";
            name = "reolink";
          }
        ];
      };
      unifi = {
        enable = true;
        address = "192.168.127.250";
      };
      home-assistant = {
        enable = true;
        address = "192.168.127.40";
        address6 = "fd00:1000:1000:1::10";
        zigbeeDevice = "/dev/serial/by-id/usb-ITead_Sonoff_Zigbee_3.0_USB_Dongle_Plus_ee67a22ffb21f0118098608fb887153e-if00-port0";
      };
      thread = {
        enable = true;
        address = "192.168.127.41";
        address6 = "fd00:1000:1000:1::11";
        device = "/dev/serial/by-id/usb-ITEAD_SONOFF_Zigbee_3.0_USB_Dongle_Plus_V2_20240217171220-if00";
      };
      matter = {
        enable = true;
        address = "192.168.127.42";
        address6 = "fd00:1000:1000:1::12";
      };
      backup = {
        enable = true;
        address = "192.168.127.60";
        restic.enable = false;
        restic.passwordFile = config.age.secrets.restic-password.path;
        rclone.configFile = config.age.secrets.rclone-config.path;
      };
    };
    observability.speedtest = {
      enable = true;
      interval = "6h";
      targets = [
        {
          name = "scaleway_fr";
          host = "ping.online.net";
          # The first public server instances are unreliable; use healthy
          # instances while retaining the same Scaleway endpoint.
          uploadPort = 5202;
          downloadPort = 5203;
        }
      ];
    };
  };

  # State version
  system.stateVersion = "24.05";
}
