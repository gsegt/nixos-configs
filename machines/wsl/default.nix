{ config, pkgs, ... }:

{
  imports = [ ../../modules ];

  nixpkgs.hostPlatform = "x86_64-linux";

  wsl = {
    enable = true;
    defaultUser = config.modules.base.userName;
  };

  modules.base = {
    enable = true;
    userName = "gsegt";
    groupName = "gsegt";
    uid = 1000;
    gid = 1000;
    hostName = "wsl";
    timeZone = "Europe/Paris";
  };

  modules.claude-code.enable = true;

  # Tools for working on this flake (see the justfile)
  environment.systemPackages = with pkgs; [
    just
    nvd
  ];

  # systemd detects WSL as a container, and upstream's fstrim units skip containers
  # (ConditionVirtualization=!container), so the weekly trim never runs. Clear the condition
  # so freed blocks are released to the VHDX and it can be compacted or shrink when sparse.
  systemd.timers.fstrim.unitConfig.ConditionVirtualization = "";
  systemd.services.fstrim.unitConfig.ConditionVirtualization = "";

  programs.nh = {
    enable = true;
    flake = "/etc/nixos";
  };
}
