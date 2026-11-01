{
  pkgs,
  config,
  lib,
  ...
}:
let
  # Flags `tailscale set` can apply to a running node, so they go in both lists.
  commonFlags =
    [
      "--advertise-exit-node"
      "--accept-dns=false"
    ]
    ++ lib.optional (
      config.router.tailscale.routes != [ ]
    ) "--advertise-routes=${lib.concatStringsSep "," config.router.tailscale.routes}";
  # Tags are only accepted at login: `tailscale set` cannot change them, so they
  # stay out of extraSetFlags.
  tagFlags = [ "--advertise-tags=tag:servers" ];
in
{
  environment.systemPackages = [ pkgs.tailscale ];

  services.tailscale = {
    enable = true;
    useRoutingFeatures = "server";
    authKeyFile = config.router.tailscale.authKeyFile;
    # Tagged identity so this router is not covered by the `src: <user>` grants
    # that give user-owned devices the whole tailnet. tag:servers has no grants.
    extraSetFlags = commonFlags;
    extraUpFlags = commonFlags ++ tagFlags;
  };
}
