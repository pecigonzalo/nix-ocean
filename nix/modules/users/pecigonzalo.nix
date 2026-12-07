{
  lib,
  pkgs,
  ...
}:
{
  users.users.pecigonzalo = {
    isNormalUser = true;
    extraGroups = lib.mkDefault [ "wheel" ];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIcvgNOfkvVYVzwgBVc5nEUoP6Sz7WkuCIPvs4d4WyLk pecigonzalo"
    ];
  };

  home-manager.users.pecigonzalo = {
    home.stateVersion = "22.05";
    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;
      includes = [
        "*.config"
      ];
      settings."*" = {
        ForwardAgent = false;
        AddKeysToAgent = "no";
        Compression = true;
        ServerAliveInterval = 0;
        ServerAliveCountMax = 3;
        HashKnownHosts = false;
        UserKnownHostsFile = "~/.ssh/known_hosts";
        ControlMaster = "no";
        ControlPath = "~/.ssh/master-%r@%n:%p";
        ControlPersist = "no";
      };
    };
    programs.tmux.enable = true;
    programs.fish.enable = true;
    programs.starship.enable = true;
    programs.fzf.enable = true;
  };
}
