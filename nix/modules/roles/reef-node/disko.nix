{
  config,
  lib,
  ...
}:
{
  config = lib.mkIf config.reefNode.longhorn.enable {
    disko.devices.disk.main.content.partitions.root.content.subvolumes."@longhorn" = {
      mountpoint = config.reefNode.longhorn.dataPath;
      mountOptions = [
        "noatime"
        "compress=zstd"
        "ssd"
        "discard=async"
        "space_cache=v2"
      ];
    };
  };
}
