# Common configuration for all reef cluster nodes
# reef: Reef cluster nodes
# hardware: Intel N150, 12GB, 512GB SSD
{ secrets, config, ... }:
{
  imports = [
    ../../modules/common/base.nix
    ../../modules/common/performance.nix
    ../../modules/common/server-tools.nix
    ../../modules/common/users.nix
    ../../modules/roles/n150
    ../../modules/roles/reef-node
  ];

  # Agenix secrets
  age.secrets.iwd-davyjones-iot = {
    file = "${secrets}/iwd-davyjones-iot.age";
    owner = "root";
    group = "root";
    mode = "0600";
  };

  age.secrets.k3s-token = {
    file = "${secrets}/k3s-token.age";
    owner = "root";
    group = "root";
    mode = "0600";
  };

  # Wireless configuration
  reefNode.wlan = {
    ssid = "DavyJones IoT";
    pskFile = config.age.secrets.iwd-davyjones-iot.path;
  };

  # k3s cluster configuration
  reefNode.cluster = {
    enable = true;
    tokenFile = config.age.secrets.k3s-token.path;
  };

  # Replicated block storage for stateful workloads. The storage class is not
  # the cluster default; workloads opt in with storageClassName = "longhorn".
  reefNode.longhorn.enable = true;

  # A generation installed for the next boot only becomes permanent after
  # `nixos-boot-confirm`, so a node that boots but cannot be reached comes
  # back on the previous generation instead of being blessed. `task deploy`
  # runs the confirmation as part of the deploy.
  ocean.bootGate = {
    enable = true;
    confirm = true;
    checksTimeout = 60;
    confirmTimeout = 600;
    checks = ''
      lan=${config.reefNode.lan.address}
      ip -4 -o addr | grep -q "$lan/"
      systemctl is-active --quiet sshd
    '';
  };
}
