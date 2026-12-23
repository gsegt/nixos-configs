{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    claude-code = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Not a flake: compose files and config the drive module is generated from.
    # After an update, run `just generate-drive`.
    opencloud-compose = {
      url = "github:opencloud-eu/opencloud-compose";
      flake = false;
    };
    nixpkgs-server.url = "github:NixOS/nixpkgs/nixos-26.11-small";
    home-manager-server = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs-server";
    };
  };

  outputs =
    {
      nixpkgs,
      nixpkgs-server,
      home-manager,
      home-manager-server,
      sops-nix,
      nixos-wsl,
      ...
    }@inputs:
    let
      # Each host picks its nixpkgs channel and the matching home-manager release,
      # everything else is shared. All flake inputs are available to modules as `inputs`.
      mkHost =
        {
          nixpkgs,
          home-manager,
          modules,
        }:
        nixpkgs.lib.nixosSystem {
          specialArgs = { inherit inputs; };
          modules = [
            home-manager.nixosModules.home-manager
            sops-nix.nixosModules.sops
          ]
          ++ modules;
        };

      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      drive-compose = pkgs.callPackage ./modules/services/drive/generate.nix {
        inherit (inputs) opencloud-compose;
      };
    in
    {
      # `nix fmt` (and `just fmt`); CI checks the same tool with `nix fmt -- --ci`.
      formatter.x86_64-linux = pkgs.nixfmt-tree;

      # The drive module's containers, generated from upstream (`just generate-drive`).
      packages.x86_64-linux.drive-compose = drive-compose;
      checks.x86_64-linux.drive-compose = pkgs.runCommand "drive-compose-up-to-date" { } ''
        diff -u --label compose.nix --label generated \
          ${./modules/services/drive/compose.nix} ${drive-compose} || {
          echo "modules/services/drive/compose.nix is out of date, run: just generate-drive" >&2
          exit 1
        }
        touch $out
      '';

      nixosConfigurations = {
        wsl = mkHost {
          inherit nixpkgs home-manager;
          modules = [
            nixos-wsl.nixosModules.wsl
            ./machines/wsl
          ];
        };
        aspire = mkHost {
          nixpkgs = nixpkgs-server;
          home-manager = home-manager-server;
          modules = [ ./machines/aspire ];
        };
      };
    };
}
