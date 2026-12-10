{
  config,
  lib,
  ...
}:
let
  dnsCfg = config.router.services.dns;

  # mDNS is a flat, link-local namespace, so aliases are derived from
  # `dnsHosts` instead of being declared twice.
  isIPv4 = value: builtins.match "([0-9]{1,3}\\.){3}[0-9]{1,3}" value != null;

  labelOf =
    entry:
    if lib.hasSuffix ".${dnsCfg.domain}" entry.name then
      lib.removeSuffix ".${dnsCfg.domain}" entry.name
    else if lib.hasInfix "." entry.name then
      null # Lives in another domain (e.g. `*.k3s.local`); not republished.
    else
      entry.name;

  candidates = lib.filter (entry: entry.name != null && entry.mdns && isIPv4 entry.target) (
    map (entry: entry // { name = labelOf entry; }) dnsCfg.dnsHosts
  );

  byLabel = lib.groupBy (entry: entry.name) candidates;

  # A name registered for several hosts has no mDNS equivalent: answers would be
  # partial and dependent on which record won. Skip those instead.
  aliases = lib.filter (alias: alias.name != config.networking.hostName) (
    lib.mapAttrsToList (name: entries: {
      inherit name;
      address = (lib.head entries).target;
    }) (lib.filterAttrs (
      _: entries: lib.length (lib.unique (map (entry: entry.target) entries)) == 1
    ) byLabel)
  );

  hostsFile = lib.concatMapStringsSep "\n" (
    alias: "${alias.address} ${alias.name}.local"
  ) aliases;
in
{
  options.router.services.dns.mdns = {
    enable = lib.mkEnableOption "publishing `dnsHosts` as mDNS `.local` aliases";
  };

  config = lib.mkIf (dnsCfg.enable && dnsCfg.mdns.enable) {
    # avahi-daemon reads this itself (avahi.hosts(5)) and answers on every
    # interface it runs on, so the aliases cost no extra process. On a name
    # collision the daemon logs an error and leaves the alias unpublished
    # instead of silently renaming it.
    environment.etc."avahi/hosts".text = hostsFile;

    # The daemon follows inotify on the file it read, not on a swapped symlink.
    systemd.services.avahi-daemon.restartTriggers = [
      config.environment.etc."avahi/hosts".source
    ];
  };
}
