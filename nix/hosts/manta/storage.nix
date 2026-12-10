# Filesystems and array housekeeping for the 4x6TB RAID10 that backs this host.
#
# Layout: four disks -> md127 (raid10 near=2, 512K chunks) -> LVM VG `main`
# -> `root` (100G) and `data` (10.28T). The md geometry is fixed: size changes
# are only supported for RAID1/4/5/6, and only with the bitmap removed, so
# capacity work happens in LVM, never in md.
{ pkgs, ... }:
let
  # mdadm runs PROGRAM as `revent mddevice component`, with no stdin. It cannot
  # be systemd-cat directly: a bare argument to systemd-cat is a command to
  # execute, which fails and drops the event. There is no MTA on this host, so
  # MAILADDR would be a black hole; the journal reaches Grafana Cloud through
  # Alloy.
  mdadmNotify = pkgs.writeShellScript "mdadm-notify" ''
    printf 'mdadm event: %s\n' "$*" | ${pkgs.systemd}/bin/systemd-cat -t mdadm-monitor -p warning
  '';
in
{
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/e3d3f7e9-f687-4bf3-a272-fc64bf7835b2";
    fsType = "ext4";
    options = [ "lazytime" ];
  };

  fileSystems."/data" = {
    device = "/dev/disk/by-uuid/72099223-8129-47b2-b56f-7e8ed76f6024";
    fsType = "ext4";
    # Nothing here reads atime; Plex and Immich would otherwise dirty an inode
    # per read. autoResize adds x-systemd.growfs, so a future `lvextend` needs
    # no manual resize2fs.
    options = [ "noatime" "lazytime" ];
    autoResize = true;
  };

  # Every array event (DegradedArray, Fail, FailSpare, DeviceDisappeared,
  # SpareActive, RebuildStarted) lands in the journal with the mdadm-monitor
  # tag, so a degraded array is visible without an on-box mailer.
  boot.swraid.mdadmConf = ''
    HOMEHOST <ignore>
    PROGRAM ${mdadmNotify}
  '';

  # No NixOS option exists for ext4 reserved blocks (tune2fs appears only in the
  # initrd ext4 module). The default 5% holds back 526 GiB on /data and 5 GiB on
  # /, for a non-root writer that does not exist here: Docker writes as root.
  systemd.services.ext4-reserve = {
    description = "Set the ext4 reserved-block percentage";
    wantedBy = [ "multi-user.target" ];
    unitConfig.RequiresMountsFor = [ "/" "/data" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${pkgs.e2fsprogs}/bin/tune2fs -m 1 /dev/main/data
      ${pkgs.e2fsprogs}/bin/tune2fs -m 2 /dev/main/root
    '';
  };

  # mdadm ships mdmonitor-oneshot.timer, the daily degraded-array reminder, but
  # nothing enables it. Its ExecStartPre points at /usr/lib/mdadm/mdadm_env.sh,
  # which does not exist here and is `-` prefixed, so it is skipped.
  systemd.timers.mdmonitor-oneshot.wantedBy = [ "timers.target" ];

  # mdadm's own mdcheck_start.service runs /usr/share/mdadm/mdcheck, which
  # nixpkgs does not ship, so the upstream scrub units cannot be enabled as-is.
  # This is the replacement: a read-only check of every stripe against its
  # mirror, reported in mismatch_cnt. It reads 5.5 TiB, so it runs at the
  # dev.raid.speed_limit_max set in performance.nix and out of the way.
  systemd.services.mdcheck = {
    description = "mdadm consistency check on /dev/md127";
    serviceConfig = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
      TimeoutStartSec = "infinity";
    };
    script = ''
      ${pkgs.mdadm}/bin/mdadm --action=check /dev/md127
      ${pkgs.mdadm}/bin/mdadm --wait /dev/md127
    '';
  };

  systemd.timers.mdcheck = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "monthly";
      Persistent = true;
      RandomizedDelaySec = "2h";
    };
  };

  # No SSD on this host, so weekly TRIM only wakes the spindles.
  services.fstrim.enable = false;
}
