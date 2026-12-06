# Immich (photos) on the upstream images.
#
# Tailnet only: the server publishes on loopback and `tailscale serve` fronts it
# with a tailnet certificate. Docker published ports bypass the NixOS firewall,
# so publishing on 0.0.0.0 would put Immich on the internet. Port 443 is already
# bound by Traefik on 0.0.0.0, so this uses the Service VIP instead of a port on
# the node's own address.
#
# URL: https://immich.<tailnet>.ts.net
#
# This drives the CLI instead of `services.tailscale.serve`: the config-file
# method can only emit plain-HTTP endpoints (it produces "TCP": {"443":
# {"HTTP": true}}), and only `--https` provisions the tailnet certificate. The
# Tailscale docs recommend the CLI method for the same reason. Tracked upstream
# in NixOS/nixpkgs#530174 and, at the root, tailscale/tailscale#18381; drop this
# unit for the module once those land.
#
# No LUKS on purpose: the volume would have to be unlocked at boot, so it would
# sit mounted anyway and add nothing against a compromised host. The isolation
# that matters is here (own network, no host mounts beyond its own data, no
# docker socket, memory caps, no-new-privileges) plus 2FA on the Immich account
# and backups that leave the box.
{
  config,
  lowPriority,
  pkgs,
  ...
}:
let
  dataDir = "/data/containers/immich";
  # Model cache sits next to the other Immich state but outside `library`,
  # which is the only directory the server mounts.
  cacheDir = "/data/containers/immich-cache";
  httpPort = 2283;
  servicePort = 443;
  # An env file with both keys rather than *_FILE: it contains
  # DB_PASSWORD=... and POSTGRES_PASSWORD=..., the same value twice, so neither
  # image has to interpret a trailing newline.
  dbEnv = config.age.secrets.immich-db-password.path;
  # The images start as root and drop privileges themselves, so cap-drop=ALL
  # needs a test run against the real image before it can be trusted here.
  hardening = [
    "--security-opt=no-new-privileges:true"
  ];
in
{
  # The container images are the source of truth for the app; the release tag
  # floats on purpose since Immich expects to be kept current and migrates its
  # database on start. Downgrades are not supported.
  #
  # `pull = "always"`: the tags above move, and the NixOS module's `newer`
  # option is not accepted by `docker run` (docker rejects it with "must be one
  # of always, missing or never"), so following the tag costs a layer check per
  # start. A tag move, including a major release, upgrades on the next restart.
  virtualisation.oci-containers.containers = {
    immich-redis = {
      image = "docker.io/valkey/valkey:9";
      pull = "always";
      networks = [ "immich" ];
      extraOptions = hardening ++ [ "--memory=512M" ];
    };

    immich-db = {
      # Upstream pins this image; it carries the VectorChord/pgvectorscale
      # extensions Immich requires.
      image = "ghcr.io/immich-app/postgres:14-vectorchord0.4.3-pgvectors0.2.0";
      pull = "always";
      environment = {
        POSTGRES_USER = "immich";
        POSTGRES_DB = "immich";
        POSTGRES_INITDB_ARGS = "--data-checksums";
        # /data is spinning rust, let the image tune Postgres for it.
        DB_STORAGE_TYPE = "HDD";
      };
      environmentFiles = [ dbEnv ];
      volumes = [ "${dataDir}/postgres:/var/lib/postgresql/data" ];
      extraOptions = hardening ++ [
        "--shm-size=128m"
        "--memory=2G"
      ];
      networks = [ "immich" ];
    };

    # Inference is batch work: it runs behind the UI instead of competing with
    # it, and yields disk time to the library reads and Plex.
    immich-machine-learning = {
      image = "ghcr.io/immich-app/immich-machine-learning:release";
      pull = "always";
      environment = {
        # Set by upstream compose; keep in sync if it ever changes.
        MACHINE_LEARNING_MODEL_REVISION = "v2";
        # i7-3770 is x86-64-v2 with four cores, so do not fan out.
        MACHINE_LEARNING_WORKERS = "1";
      };
      volumes = [ "${cacheDir}:/cache" ];
      extraOptions = hardening ++ lowPriority ++ [ "--memory=6G" ];
      networks = [ "immich" ];
    };

    immich-server = {
      image = "ghcr.io/immich-app/immich-server:release";
      pull = "always";
      dependsOn = [
        "immich-db"
        "immich-redis"
        "immich-machine-learning"
      ];
      environment = {
        DB_HOSTNAME = "immich-db";
        DB_USERNAME = "immich";
        DB_DATABASE_NAME = "immich";
        REDIS_HOSTNAME = "immich-redis";
        IMMICH_MACHINE_LEARNING_URL = "http://immich-machine-learning:3003";
      };
      environmentFiles = [ dbEnv ];
      ports = [ "127.0.0.1:${toString httpPort}:${toString httpPort}" ];
      volumes = [ "${dataDir}/library:/data" ];
      # Hardware transcoding needs both nodes: VA-API opens renderD128 for the
      # codec work and card0 for the legacy QSV/VA display path. Same set as Plex
      # on this host.
      #
      # The acceleration mode itself lives in the Immich admin config, not here
      # (v3 has no config file/API for it). What this GPU can do on Ivy Bridge,
      # measured inside this image:
      #   vaapi h264 encode -> ok      (i965, the only driver that supports Gen7)
      #   vaapi hevc/av1 encode -> EINVAL, no such encoder on HD 4000
      #   qsv init -> fails, jellyfin-ffmpeg drives QSV through oneVPL/iHD,
      #               which starts at Broadwell
      # So: accel = vaapi, targetVideoCodec = h264, hardware decoding off. QSV and
      # the VP9/AV1/HEVC targets cannot work here and just queue failed jobs.
      extraOptions = hardening ++ [
        "--device=/dev/dri/renderD128:/dev/dri/renderD128"
        "--device=/dev/dri/card0:/dev/dri/card0"
        "--memory=4G"
      ];
      networks = [ "immich" ];
    };
  };

  # /data is on the array, make sure it is up before anything writes under it.
  # Machine learning is easy to forget: with the mount late, it writes the model
  # cache to the root filesystem and re-downloads it after the next reboot.
  systemd.services.docker-immich-server.unitConfig.RequiresMountsFor = [ dataDir ];
  systemd.services.docker-immich-db.unitConfig.RequiresMountsFor = [ dataDir ];
  systemd.services.docker-immich-machine-learning.unitConfig.RequiresMountsFor = [ cacheDir ];

  # `tailscale serve` terminates TLS with the tailnet certificate and proxies to
  # the loopback port, so nothing listens on the public interfaces.
  #
  # tailscaled is Type=notify but reports readiness before the backend reaches
  # Running, so ordering alone still lets `tailscale serve` fail on boot with
  # "unexpected state: NoState". Wait for the backend, and retry in case the
  # tailnet comes up after the wait window.
  systemd.services.immich-tailnet = {
    description = "Expose Immich on the tailnet with tailscale serve";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "tailscaled.service"
      "docker-immich-server.service"
    ];
    after = [
      "tailscaled.service"
      "docker-immich-server.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = 10;
    };
    script = ''
      set -eu
      ts=${config.services.tailscale.package}/bin/tailscale
      for _ in $(${pkgs.coreutils}/bin/seq 1 30); do
        if $ts status --json | ${pkgs.gnugrep}/bin/grep -q '"BackendState": "Running"'; then
          break
        fi
        ${pkgs.coreutils}/bin/sleep 2
      done
      # Service VIP on 443, with a cert for immich.<tailnet>.ts.net.
      # `--https` refuses to replace a plain-HTTP endpoint on the same port, so
      # drop stale config for the service first (the config-file method leaves
      # one behind as "HTTP": true).
      $ts serve clear svc:immich >/dev/null 2>&1 || true
      $ts serve --service=svc:immich --https=${toString servicePort} http://127.0.0.1:${toString httpPort}
    '';
  };
}
