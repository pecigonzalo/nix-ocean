# SIDE A (a vinyl collection app) from the upstream images.
#
# Tailnet only: the web container publishes on loopback and `tailscale serve`
# fronts it with a tailnet certificate for a Service named side-a. Nothing is
# published on the node's own address and nothing is registered with Traefik, so
# there is no public route and no Authelia in front of it.
#
# The browser only ever talks to the web origin; Next proxies /api to the API
# over the side-a network, which is why the API publishes no port.
#
# Images come from the upstream release workflow, which builds and pushes on a
# tag. The api image is also what the migration unit runs, so an image bump
# applies migrations before the new API starts.
#
# Rolling, not pinned: the containers track :latest and `side-a-update` swaps
# them when the hook fires, or within six hours without it, so the application
# owner can release without access to this host. The cost is that his CI is the
# release gate for this machine and a migration cannot be rolled back. Switch to
# a floating vN tag before 1.0 if breaking changes should need a commit here.
#
# `side-a-hook` is how he triggers that swap: the connection itself is the
# signal, and the only action it can take is starting the update unit.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  dataDir = "/data/containers/side-a";
  httpPort = 3000;
  hookPort = 9000;

  images = {
    api = "ghcr.io/stillpoch84/side-a-api:latest";
    web = "ghcr.io/stillpoch84/side-a-web:latest";
  };

  # Not secret, so it lives here where it is reviewable. The database
  # credentials arrive separately in the agenix env file.
  publicEnv = {
    ENVIRONMENT = "production";
    COOKIE_SECURE = "true";
    WEB_ORIGIN = "https://side-a.hydra-micro.ts.net";
    COVER_ART_DISPLAY_ENABLED = "true";
  };
  publicEnvFile = pkgs.writeText "side-a.env" (
    lib.concatStringsSep "\n" (lib.mapAttrsToList (k: v: "${k}=${v}") publicEnv) + "\n"
  );

  envFile = config.age.secrets.side-a-env.path;
  ghcrToken = config.age.secrets.side-a-ghcr-token.path;
  docker = "${pkgs.docker}/bin/docker";
  systemctl = "${config.systemd.package}/bin/systemctl";

  hardening = [ "--security-opt=no-new-privileges:true" ];

  # The app containers run as non-root and listen above 1024, so the default
  # capability set is pure surface. The database keeps it: its upstream entrypoint
  # starts as root to chown its data directory before dropping to postgres.
  unprivileged = hardening ++ [ "--cap-drop=ALL" ];
in
{
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0755 root root -"
  ];

  virtualisation.oci-containers.containers = {
    side-a-db = {
      image = "docker.io/library/postgres:16-alpine";
      volumes = [ "${dataDir}/postgres:/var/lib/postgresql/data" ];
      environmentFiles = [ envFile ];
      # Its own network, shared only with the API, so a compromised web container
      # cannot reach the database at all.
      networks = [ "side-a-db" ];
      extraOptions = hardening ++ [
        "--memory=1G"
        "--cpus=2"
        "--pids-limit=100"
        # The dev compose calls this database "postgres". Keeping the alias means
        # DATABASE_URL works whichever of the two names it was written with.
        "--network-alias=postgres"
      ];
    };

    side-a-api = {
      image = images.api;
      dependsOn = [ "side-a-db" ];
      environmentFiles = [ envFile ];
      # Kept off publicEnv, which the migration unit also reads and has no
      # use for. One mounted directory holds everything the API writes, the
      # way ${dataDir}/postgres holds everything the database writes.
      environment = publicEnv // {
        COVER_ART_IMAGE_CACHE_DIR = "/var/lib/side-a/covers";
        COVER_ART_IMAGE_CACHE_MAX_BYTES = "268435456";
        AVATAR_STORAGE_DIR = "/var/lib/side-a/avatars";
      };
      volumes = [ "${dataDir}/api:/var/lib/side-a" ];
      # side-a first, so --network-alias below lands on the network web is on.
      networks = [
        "side-a"
        "side-a-db"
      ];
      extraOptions = unprivileged ++ [
        "--memory=512M"
        "--cpus=1"
        "--pids-limit=200"
        # The API writes only to the cover cache mount above. Bytecode is off
        # and the only other scratch space it could want is /tmp.
        "--read-only"
        "--tmpfs=/tmp:size=32m"
        # next.config.ts bakes this name into the /api rewrite at build time.
        "--network-alias=api"
      ];
    };

    side-a-web = {
      image = images.web;
      dependsOn = [ "side-a-api" ];
      networks = [ "side-a" ];
      ports = [ "127.0.0.1:${toString httpPort}:3000" ];
      extraOptions = unprivileged ++ [
        "--memory=512M"
        "--cpus=1"
        "--pids-limit=200"
        # The Next server writes its incremental cache under .next/cache. A tmpfs
        # there keeps the image filesystem read-only without breaking it.
        "--read-only"
        "--tmpfs=/app/.next/cache:size=64m"
        "--tmpfs=/tmp:size=64m"
      ];
    };
  };

  systemd.services = {
    # The packages are private, so docker needs credentials before any image can
    # be pulled.
    side-a-ghcr-login = {
      description = "Log in to ghcr.io for the SIDE A images";
      wants = [ "docker.service" ];
      after = [ "docker.service" ];
      requiredBy = [
        "side-a-migrate.service"
        "docker-side-a-api.service"
        "docker-side-a-web.service"
      ];
      before = [
        "side-a-migrate.service"
        "docker-side-a-api.service"
        "docker-side-a-web.service"
      ];
      # docker resolves its config dir from HOME, which a unit does not have.
      environment.DOCKER_CONFIG = "/root/.docker";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = 15;
      };
      script = ''
        ${docker} login ghcr.io --username pecigonzalo --password-stdin < ${ghcrToken}
      '';
    };

    # The API must not start against an old schema, and a broken migration has to
    # stop the deploy rather than leave the previous version serving.
    side-a-migrate = {
      description = "Apply SIDE A database migrations";
      wants = [ "docker-networks.service" ];
      requires = [ "docker-side-a-db.service" ];
      after = [
        "docker-networks.service"
        "docker-side-a-db.service"
      ];
      before = [ "docker-side-a-api.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        # A started container is not a database that accepts connections.
        for _ in $(${pkgs.coreutils}/bin/seq 1 30); do
          if ${docker} exec side-a-db pg_isready -q; then
            break
          fi
          ${pkgs.coreutils}/bin/sleep 2
        done

        ${docker} run --rm \
          --network side-a-db \
          --env-file ${envFile} \
          --env-file ${publicEnvFile} \
          ${images.api} \
          alembic upgrade head
      '';
    };

    # Mutable `latest` only means anything if something pulls it. This also
    # orders the swap: the migration runs before the API restarts on the new
    # image.
    side-a-update = {
      description = "Pull the SIDE A images and restart when they changed";
      wants = [ "docker.service" ];
      after = [ "docker.service" ];
      environment.DOCKER_CONFIG = "/root/.docker";
      script = ''
        set -eu
        ${docker} pull ${images.api}
        ${docker} pull ${images.web}

        running() {
          ${docker} inspect --format '{{.Image}}' "$1" 2>/dev/null || echo none
        }
        pulled() {
          ${docker} image inspect --format '{{.Id}}' "$1"
        }

        if [ "$(running side-a-api)" = "$(pulled ${images.api})" ] \
          && [ "$(running side-a-web)" = "$(pulled ${images.web})" ]; then
          echo "already current"
          exit 0
        fi

        ${systemctl} restart \
          side-a-migrate.service \
          docker-side-a-api.service \
          docker-side-a-web.service
      '';
    };

    # Socket activated, so no process runs until something connects. Nothing in
    # the request is inspected for content: the connection is the whole signal.
    # The request line and headers are drained only so the caller is not left
    # waiting, and the reply is fixed.
    #
    # Authentication is the path: the listener is loopback only, and the tailnet
    # service mounts it at /update, so reaching it already requires tailnet access
    # and the grant.
    "side-a-hook@" = {
      description = "Trigger a SIDE A image update";
      serviceConfig = {
        Type = "oneshot";
        StandardInput = "socket";
        StandardOutput = "socket";
        Environment = [ "LC_ALL=C" ];
      };
      script = ''
        # Drain with a bound on the whole exchange, not just on each read. A
        # per-read timeout alone lets a client trickle a line every second and
        # hold one of the four connection slots indefinitely. Nothing read here
        # is interpreted: it is discarded so the caller is not left waiting.
        deadline=$((SECONDS + 3))
        while [ "$SECONDS" -lt "$deadline" ] && IFS= read -r -t 1 line; do
          [ -z "$line" ] && break
        done || true

        rc=0
        ${systemctl} start side-a-update.service >/dev/null 2>&1 || rc=1
        status=200 reason=OK
        [ "$rc" -eq 0 ] || { status=500; reason=Error; }

        # The caller has no shell here, so hand back what the update said.
        out=$(${config.systemd.package}/bin/journalctl -u side-a-update --no-pager -n 3 -o cat 2>&1 || true)
        printf 'HTTP/1.1 %s %s\r\nContent-Type: text/plain\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' \
          "$status" "$reason" "''${#out}" "$out"
      '';
    };

    # `tailscale serve` terminates TLS with the tailnet certificate and proxies to
    # the loopback port, so nothing listens on the public interfaces.
    #
    # tailscaled is Type=notify but reports readiness before the backend reaches
    # Running, so ordering alone still lets `tailscale serve` fail on boot with
    # "unexpected state: NoState". Wait for the backend, and retry in case the
    # tailnet comes up after the wait window.
    side-a-tailnet = {
      description = "Expose SIDE A on the tailnet with tailscale serve";
      wantedBy = [ "multi-user.target" ];
      wants = [ "tailscaled.service" ];
      after = [ "tailscaled.service" ];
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
        # Service VIP on 443, with a cert for side-a.<tailnet>.ts.net. The hook is
        # a path on the same service so it needs no second grant.
        $ts serve clear svc:side-a >/dev/null 2>&1 || true
        $ts serve --service=svc:side-a --https=443 http://127.0.0.1:${toString httpPort}
        $ts serve --service=svc:side-a --https=443 --set-path=/update http://127.0.0.1:${toString hookPort}
      '';
    };

    docker-side-a-api = {
      requires = [ "side-a-migrate.service" ];
      after = [ "side-a-migrate.service" ];
      # The mounted root lives on the array, so the mount has to be up before
      # the directory below is created or fixed.
      unitConfig.RequiresMountsFor = [ dataDir ];
      # Docker creates a missing bind source as root, and tmpfiles cannot be
      # pointed at this path: /data/containers belongs to another user, so its
      # safety check refuses the transition. The unit owns the directory
      # instead, and install -d fixes an existing one as well as creating it.
      # Only the root is made here. The API creates covers/ and avatars/ inside
      # it on first use, so a new writable path needs no unit change.
      # Postgres is not included on purpose: its entrypoint starts as root and
      # chowns its own data directory before dropping privileges.
      preStart = lib.mkBefore ''
        ${pkgs.coreutils}/bin/install -d -m 0755 -o root -g root ${dataDir}
        ${pkgs.coreutils}/bin/install -d -m 0750 -o 10001 -g 10001 ${dataDir}/api
      '';
    };

    "docker-side-a-db".unitConfig.RequiresMountsFor = [ dataDir ];
  };

  systemd.sockets.side-a-hook = {
    wantedBy = [ "sockets.target" ];
    listenStreams = [ "127.0.0.1:${toString hookPort}" ];
    socketConfig = {
      Accept = true;
      MaxConnections = 4;
    };
  };

  # Fallback for a release whose hook never fired. Delete this block to make
  # deploys hook only.
  systemd.timers.side-a-update = {
    description = "Check for new SIDE A images";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 00/6:00:00";
      RandomizedDelaySec = "5m";
      Persistent = true;
    };
  };
}
