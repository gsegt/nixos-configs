{
  pkgs,
  lib,
  config,
  ...
}:

let
  service = "drive";
  subdomain = service;
  uri = "${subdomain}.${config.modules.services.reverse-proxy.domain}";
  office_subdomain = "office";
  office_uri = "${office_subdomain}.${config.modules.services.reverse-proxy.domain}";
  opencloud_volume_dir = "${cfg.volumeDir}/opencloud";
  opencloud_data_dir = "${opencloud_volume_dir}/data";
  opencloud_config_dir = "${opencloud_volume_dir}/config";
  opencloud_uid = 1000;
  opencloud_gid = 1000;
  opencloud_port = 9200;
  euro_office_port = 9900;
  opencloud = config.virtualisation.oci-containers.containers."drive-opencloud";
  cfg = config.modules.services.${service};
in
{
  # The containers, and the `enable` option, are generated from upstream's
  # compose files: `just generate-drive`. This file adds what they don't cover.
  imports = [ ./compose.nix ];

  options.modules.services.${service} = {
    volumeDir = lib.mkOption {
      type = lib.types.path;
    };
  };

  config = lib.mkIf cfg.enable {
    # The generated containers take these from .env.
    assertions = [
      {
        assertion =
          lib.elem "${opencloud_config_dir}:/etc/opencloud:rw" opencloud.volumes
          && lib.elem "${opencloud_data_dir}:/var/lib/opencloud:rw" opencloud.volumes;
        message = "modules.services.${service}: OC_CONFIG_DIR and OC_DATA_DIR in .env must be ${opencloud_config_dir} and ${opencloud_data_dir}.";
      }
      {
        assertion =
          opencloud.environment."OC_URL" == "https://${uri}"
          && opencloud.environment."COLLABORATION_APP_ADDR" == "https://${office_uri}";
        message = "modules.services.${service}: OC_DOMAIN and EURO_OFFICE_DOMAIN in .env must be ${uri} and ${office_uri}.";
      }
      {
        # OpenCloud reuses the SMTP password of the mail module
        assertion = config.modules.services.mail.enable;
        message = "modules.services.${service} needs modules.services.mail for its emails.";
      }
    ];

    sops.secrets = {
      "drive/euro-office/jwt_secret" = { };
      "drive/opencloud/admin_password" = { };
    };
    sops.templates = {
      "drive/euro-office.env" = {
        content = ''
          JWT_SECRET=${config.sops.placeholder."drive/euro-office/jwt_secret"}
        '';
        restartUnits = [ "podman-drive-euro-office.service" ];
      };
      "drive/opencloud.env" = {
        content = ''
          IDM_ADMIN_PASSWORD=${config.sops.placeholder."drive/opencloud/admin_password"}
          NOTIFICATIONS_SMTP_PASSWORD=${config.sops.placeholder."mail/msmtp/password"}
        '';
        restartUnits = [ "podman-drive-opencloud.service" ];
      };
    };

    # Each container unit creates its own folders below (preStart): tmpfiles
    # refuses to create paths owned by another user under volumeDir, which
    # the user owns ("unsafe path transition").
    systemd.tmpfiles.rules = [
      "d ${cfg.volumeDir} 0755 ${config.modules.base.userName} ${config.modules.base.groupName} - -"
    ];

    services.${config.modules.services.reverse-proxy.service} = {
      virtualHosts."${uri}".extraConfig = ''
        reverse_proxy localhost:${toString opencloud_port}
      '';
      virtualHosts."${office_uri}".extraConfig = ''
        reverse_proxy localhost:${toString euro_office_port}
      '';
    };

    modules.services.dyndns-ovh.subdomains = [
      subdomain
      office_subdomain
    ];

    fileSystems."/usr/share/fonts/truetype" =
      let
        fontDir = pkgs.symlinkJoin {
          name = "euro-office-fonts";
          paths = with pkgs; [
            corefonts
          ];
        };
      in
      {
        device = "${fontDir}/share/fonts";
        fsType = "none";
        options = [ "bind" ];
      };

    # Additions to the generated containers
    virtualisation.oci-containers.containers = {
      "drive-euro-office".environmentFiles = [
        config.sops.templates."drive/euro-office.env".path
      ];
      "drive-opencloud".environmentFiles = [
        config.sops.templates."drive/opencloud.env".path
      ];
      "drive-thumbnails" = {
        # Upstream's `read_only`, which compose2nix drops.
        extraOptions = [ "--read-only" ];
        # Upstream's `service_healthy`: opencloud starts once this is healthy.
        podman.sdnotify = "healthy";
      };
    };

    systemd.services."podman-drive-opencloud".preStart = ''
      for d in ${opencloud_volume_dir} ${opencloud_config_dir} ${opencloud_data_dir}; do
        [ -d "$d" ] || install -d -m 0755 -o ${toString opencloud_uid} -g ${toString opencloud_gid} "$d"
      done
    '';
  };
}
