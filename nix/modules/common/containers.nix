{ config, lib, ... }:
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          memoryLimit = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Systemd MemoryMax for this container.";
          };

          # cgroup weights, applied to the unit that runs systemd-nspawn so they
          # cover everything inside the container. Both only matter under
          # contention and systemd's default is 100, so batch work (hashing,
          # syncing, backups) sets a lower number to yield to the interactive
          # containers and the router itself. A lower weight is not a cap: the
          # container still uses every idle core.
          cpuWeight = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Systemd CPUWeight for this container.";
          };

          ioWeight = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Systemd IOWeight for this container.";
          };
        };
      }
    );
  };

  config.systemd.services = lib.mapAttrs' (name: cfg: {
    name = "container@${name}";
    value = {
      serviceConfig = lib.filterAttrs (_: value: value != null) {
        MemoryMax = cfg.memoryLimit;
        CPUWeight = cfg.cpuWeight;
        IOWeight = cfg.ioWeight;
      };
    };
  }) config.containers;
}
