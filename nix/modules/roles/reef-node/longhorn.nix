{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.reefNode.longhorn;

  storagePackages = with pkgs; [
    cryptsetup
    e2fsprogs
    nfs-utils
    openiscsi
    util-linux
  ];

  values = {
    persistence = {
      createStorageClass = true;
      # Keep local-path as the cluster default. Tangled PVCs request Longhorn
      # explicitly so the cluster does not gain two default StorageClasses.
      defaultClass = false;
      defaultClassReplicaCount = cfg.replicaCount;
      defaultFsType = "ext4";
      # Tangled keeps repository and identity state here. A deleted claim
      # should not destroy that state.
      reclaimPolicy = "Retain";
      volumeBindingMode = "WaitForFirstConsumer";
    };
    defaultSettings = {
      defaultReplicaCount = cfg.replicaCount;
      defaultDataPath = cfg.dataPath;
      storageMinimalAvailablePercentage = cfg.storageMinimalAvailablePercentage;
      storageOverProvisioningPercentage = cfg.storageOverProvisioningPercentage;
      # Keep the replicas on separate nodes. A soft anti-affinity would not
      # help on a three-node cluster and would weaken recovery from node loss.
      replicaSoftAntiAffinity = false;
      upgradeChecker = false;
    };
  };
in
{
  options.reefNode.longhorn = {
    enable = lib.mkEnableOption "Longhorn replicated block storage";

    chartVersion = lib.mkOption {
      type = lib.types.str;
      default = "1.13.1";
      description = "Longhorn Helm chart version installed by the k3s Helm controller.";
    };

    replicaCount = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3;
      description = "Replica count for Longhorn volumes.";
    };

    dataPath = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/longhorn";
      description = "Host directory where Longhorn stores volume replicas.";
    };

    storageMinimalAvailablePercentage = lib.mkOption {
      type = lib.types.ints.between 1 100;
      default = 25;
      description = "Minimum free disk percentage before a Longhorn disk becomes unschedulable.";
    };

    storageOverProvisioningPercentage = lib.mkOption {
      type = lib.types.ints.between 100 1000;
      default = 100;
      description = "Maximum allocation percentage relative to the Longhorn disk size.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = storagePackages;

    # Longhorn attaches volumes through the host iSCSI initiator. Each node
    # needs its own initiator name. The date is part of the IQN namespace and
    # stays fixed; this is the reverse of the internal reef.home domain.
    services.openiscsi = {
      enable = true;
      name = "iqn.2026-12.home.reef:${lib.toLower config.networking.hostName}";
    };

    # Longhorn needs NFSv4 for RWX volumes and for backups.
    boot.supportedFilesystems = [ "nfs" ];

    systemd.tmpfiles.rules = [
      "d ${cfg.dataPath} 0755 root root -"
      # Longhorn runs host tools through nsenter, but keeps the container PATH.
      # NixOS installs its tools in /run/current-system/sw/bin, so expose that
      # directory where the Longhorn containers look.
      "d /usr/local 0755 root root -"
      "L+ /usr/local/bin - - - - /run/current-system/sw/bin"
    ];

    systemd.services.k3s = {
      after = [
        "iscsid.service"
        "var-lib-longhorn.mount"
      ];
      wants = [
        "iscsid.service"
      ];
      requires = [
        "var-lib-longhorn.mount"
      ];
      path = storagePackages;
    };

    # The k3s Helm controller installs Longhorn after the host prerequisites
    # exist. Keep the release on the init node like the other cluster add-ons.
    services.k3s.manifests.longhorn = lib.mkIf config.reefNode.cluster.isInitNode {
      target = "longhorn.yaml";
      content = {
        apiVersion = "helm.cattle.io/v1";
        kind = "HelmChart";
        metadata = {
          name = "longhorn";
          namespace = "kube-system";
        };
        spec = {
          repo = "https://charts.longhorn.io";
          chart = "longhorn";
          version = cfg.chartVersion;
          targetNamespace = "longhorn-system";
          createNamespace = true;
          # A failed install should be retried. Reinstalling can remove the
          # release and its resources.
          failurePolicy = "retry";
          valuesContent = builtins.toJSON values;
        };
      };
    };
  };
}
