{
  lib,
  ...
}:
{
  imports = [
    ./networking.nix
    ./tailscale.nix
    ./dns-dhcp.nix
    ./mdns.nix
    ./unifi.nix
    ./home-assistant.nix
    ./thread.nix
    ./matter.nix
    ./observability.nix
    ./speedtest.nix
    ./backup.nix
    ./boot-gate.nix
  ];

  options = {
    router = {
      wan = {
        mac = lib.mkOption {
          type = lib.types.str;
          description = "WAN interface MAC address";
        };
      };
      lan = {
        mac = lib.mkOption {
          type = lib.types.str;
          description = "LAN interface MAC address";
        };
        address = lib.mkOption {
          type = lib.types.str;
          description = "LAN IP address";
        };
        prefixLength = lib.mkOption {
          type = lib.types.int;
          default = 24;
          description = "LAN prefix length";
        };
        ula = lib.mkOption {
          type = lib.types.str;
          default = "fd00:1000:1000:1::/64";
          description = "LAN IPv6 ULA subnet advertised to clients via SLAAC";
        };
        address6 = lib.mkOption {
          type = lib.types.str;
          default = "fd00:1000:1000:1::1";
          description = "LAN IPv6 ULA address of the router (RA source)";
        };
        prefixLength6 = lib.mkOption {
          type = lib.types.int;
          default = 64;
          description = "LAN IPv6 prefix length";
        };
      };
      sqm = {
        downloadSpeed = lib.mkOption {
          type = lib.types.str;
          default = "900mbit";
          description = "CAKE download shaping rate";
        };
        uploadSpeed = lib.mkOption {
          type = lib.types.str;
          default = "900mbit";
          description = "CAKE upload shaping rate";
        };
      };
      tailscale = {
        routes = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Routes to advertise";
        };
        authKeyFile = lib.mkOption {
          type = lib.types.path;
          description = "Path to Tailscale auth key file";
        };
      };
      services = {
        dns = {
          enable = lib.mkEnableOption "Enable DNS service";
          address = lib.mkOption {
            type = lib.types.str;
          };
          address6 = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "IPv6 ULA address";
          };
          upstreams = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [
              "1.1.1.1"
              "8.8.8.8"
              "8.8.4.4"
            ];
          };
          domain = lib.mkOption {
            type = lib.types.str;
            default = "home";
            description = ''
              Internal DNS domain. dnsmasq appends it to DHCP leases and AdGuard
              scopes its local upstream to it. `dnsHosts` names are absolute, so
              they have to carry the same suffix.
            '';
          };
          dnsHosts = lib.mkOption {
            type = lib.types.listOf (
              lib.types.submodule {
                options = {
                  name = lib.mkOption {
                    type = lib.types.str;
                    description = "Hostname";
                  };
                  target = lib.mkOption {
                    type = lib.types.str;
                    description = "Target host or IP address";
                  };
                  mdns = lib.mkOption {
                    type = lib.types.bool;
                    default = true;
                    description = ''
                      Also publish `<label>.local` over mDNS when `target` is a
                      single IPv4 address. Disable for names a container already
                      advertises itself, or that map to several addresses.
                    '';
                  };
                };
              }
            );
            default = [ ];
            description = "Custom DNS host mappings";
          };
        };
        dhcp = {
          enable = lib.mkEnableOption "Enable DHCP service";
          start = lib.mkOption {
            type = lib.types.str;
            description = "DHCP range start address";
          };
          end = lib.mkOption {
            type = lib.types.str;
            description = "DHCP range end address";
          };
          dhcpHosts = lib.mkOption {
            type = lib.types.listOf (
              lib.types.submodule {
                options = {
                  name = lib.mkOption {
                    type = lib.types.str;
                    description = "Hostname";
                  };
                  ip = lib.mkOption {
                    type = lib.types.str;
                    description = "IP address";
                  };
                  mac = lib.mkOption {
                    type = lib.types.str;
                    description = "MAC address";
                  };
                };
              }
            );
            default = [ ];
            description = "Static DHCP host mappings";
          };
        };
        unifi = {
          enable = lib.mkEnableOption "Enable Unifi service";
          address = lib.mkOption {
            type = lib.types.str;
            description = "Unifi controller address";
          };
          address6 = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "IPv6 ULA address";
          };
        };
        thread = {
          enable = lib.mkEnableOption "Enable OpenThread Border Router service";
          address = lib.mkOption {
            type = lib.types.str;
            description = "OpenThread Border Router address";
          };
          address6 = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "IPv6 ULA address";
          };
          device = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Thread radio USB device path";
          };
        };
        matter = {
          enable = lib.mkEnableOption "Enable Matter server service";
          address = lib.mkOption {
            type = lib.types.str;
            description = "Matter server address";
          };
          address6 = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "IPv6 ULA address";
          };
        };
        home-assistant = {
          enable = lib.mkEnableOption "Enable HomeAssistant service";
          address = lib.mkOption {
            type = lib.types.str;
            description = "Unifi controller address";
          };
          address6 = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "IPv6 ULA address";
          };
          zigbeeDevice = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Zigbee USB device path";
          };
        };
      };
    };
  };
}
