{
  pkgs,
  config,
  lib,
  ...
}:
let
  tailscaleFlags =
    [
      "--advertise-exit-node"
      "--accept-dns=false"
    ]
    ++ lib.optional (
      config.router.tailscale.routes != [ ]
    ) "--advertise-routes=${lib.concatStringsSep "," config.router.tailscale.routes}";
in
{
  environment.systemPackages = [ pkgs.tailscale ];

  services.tailscale = {
    enable = true;
    useRoutingFeatures = "server";
    authKeyFile = config.router.tailscale.authKeyFile;
    # Tagged identity so this router is not covered by the `src: <user>` grants
    # that give user-owned devices the whole tailnet. tag:servers has no grants.
    # tag:exit labels the exit node; it does not gate its use, that is the
    # autogroup:internet grant. Only set at login, hence up-only: `tailscale set`
    # cannot change tags on a running node.
    extraUpFlags = tailscaleFlags ++ [ "--advertise-tags=tag:servers,tag:exit" ];
    extraSetFlags = tailscaleFlags;
  };
}
