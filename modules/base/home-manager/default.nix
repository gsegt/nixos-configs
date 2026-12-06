{
  pkgs,
  lib,
  config,
  inputs,
  home-manager,
  sops,
  ...
}:

let
  cfg = config.modules.base.home-manager;
in
{
  options.modules.base.home-manager = {
    enable = lib.mkEnableOption "Whether to enable custom home-manager settings.";
  };

  config = lib.mkIf cfg.enable {
    sops.secrets."user".neededForUsers = true; # Ensure password is available before creating user

    users = {
      users.${config.modules.base.userName} = {
        isNormalUser = true;
        uid = config.modules.base.uid;
        group = config.modules.base.groupName;
        extraGroups = [
          "users"
          "wheel"
        ];
        hashedPasswordFile = config.sops.secrets."user".path;
        openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDwPeKHdo/JDZ4TsrOVzgY2mEjTi1vL6UZzJ4ulaJpaY"
        ];
        shell = pkgs.zsh;
      };
      groups = {
        ${config.modules.base.groupName} = {
          gid = config.modules.base.gid;
        };
      };
    };

    security.sudo.wheelNeedsPassword = false;

    # Needs to be installed system wide for user to login; home-manager does the rest
    programs.zsh = {
      enable = true;
      enableGlobalCompInit = false; # home-manager runs compinit, running it twice slows startup
      promptInit = ""; # starship draws the prompt
    };

    home-manager = {
      useGlobalPkgs = true;
      useUserPackages = true;
      extraSpecialArgs = {
        inherit inputs;
        userName = config.modules.base.userName;
      };
      users.${config.modules.base.userName} = import ../../../users/${config.modules.base.userName};
    };
  };
}
