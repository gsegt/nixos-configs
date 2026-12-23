{
  pkgs,
  lib,
  config,
  ...
}:

let
  service = "notes";
  subdomain = service;
  uri = "${subdomain}.${config.modules.services.reverse-proxy.domain}";
  joplin_volume_dir = "${cfg.volumeDir}/joplin";
  joplin_data_dir = "${joplin_volume_dir}/data";
  joplin_uid = 1001;
  joplin_gid = 1001;
  joplin_port = 22300;
  postgres_volume_dir = "${cfg.volumeDir}/postgres";
  postgres_data_dir = "${postgres_volume_dir}/data";
  postgres_uid = 70;
  postgres_gid = 70;
  cfg = config.modules.services.${service};
in
{
  options.modules.services.${service} = {
    enable = lib.mkEnableOption "Whether to enable custom ${service} settings.";

    volumeDir = lib.mkOption {
      type = lib.types.path;
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets = {
      "notes/joplin/env" = { };
      "notes/postgres/env" = { };
    };

    # Each container unit creates its own folders below (preStart): tmpfiles
    # refuses to create paths owned by another user under volumeDir, which
    # the user owns ("unsafe path transition").
    systemd.tmpfiles.rules = [
      "d ${cfg.volumeDir} 0755 ${config.modules.base.userName} ${config.modules.base.groupName} - -"
    ];

    services.${config.modules.services.reverse-proxy.service} = {
      virtualHosts."${uri}".extraConfig = ''
        reverse_proxy localhost:${toString joplin_port}
      '';
    };

    modules.services.dyndns-ovh.subdomains = [ subdomain ];

    # Containers
    virtualisation.oci-containers.containers."notes-joplin" = {
      image = "docker.io/joplin/server:3.8.1@sha256:389203934a6cd710742db0d760be0a71e0fe18777a7f6851dd6bfca6372fb232";
      environment = {
        "APP_BASE_URL" = "https://${uri}";
        "APP_PORT" = "22300";
        "DB_CLIENT" = "pg";
        "POSTGRES_DATABASE" = "joplin";
        "POSTGRES_HOST" = "notes-postgres";
        "POSTGRES_PORT" = "5432";
        "STORAGE_DRIVER" = "Type=Filesystem; Path=/data";
      };
      environmentFiles = [
        config.sops.secrets."notes/joplin/env".path
      ];
      volumes = [
        "${joplin_data_dir}:/data:rw"
      ];
      ports = [
        "${toString joplin_port}:22300/tcp"
      ];
      labels = {
        "compose2nix.settings.sops.secrets" = "notes/joplin/env";
      };
      dependsOn = [
        "notes-postgres"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=joplin"
        "--network=notes"
      ];
    };
    systemd.services."podman-notes-joplin" = {
      preStart = ''
        for d in ${joplin_volume_dir} ${joplin_data_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString joplin_uid} -g ${toString joplin_gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-notes.service"
      ];
      requires = [
        "podman-network-notes.service"
      ];
      partOf = [
        "podman-compose-notes-root.target"
      ];
      wantedBy = [
        "podman-compose-notes-root.target"
      ];
    };
    virtualisation.oci-containers.containers."notes-postgres" = {
      image = "docker.io/library/postgres:16.16-alpine@sha256:e7642ac3e515e24afb33f63eb6a21f3326e4c0ae6110129f5ef206ee48502c93";
      environment = {
        "POSTGRES_DB" = "joplin";
      };
      environmentFiles = [
        config.sops.secrets."notes/postgres/env".path
      ];
      volumes = [
        "${postgres_data_dir}:/var/lib/postgresql/data:rw"
      ];
      labels = {
        "compose2nix.settings.sops.secrets" = "notes/postgres/env";
      };
      log-driver = "journald";
      extraOptions = [
        "--network-alias=postgres"
        "--network=notes"
      ];
    };
    systemd.services."podman-notes-postgres" = {
      preStart = ''
        for d in ${postgres_volume_dir} ${postgres_data_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString postgres_uid} -g ${toString postgres_gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-notes.service"
      ];
      requires = [
        "podman-network-notes.service"
      ];
      partOf = [
        "podman-compose-notes-root.target"
      ];
      wantedBy = [
        "podman-compose-notes-root.target"
      ];
    };

    # Networks
    systemd.services."podman-network-notes" = {
      path = [ pkgs.podman ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStop = "podman network rm -f notes";
      };
      script = ''
        podman network inspect notes || podman network create notes
      '';
      partOf = [ "podman-compose-notes-root.target" ];
      wantedBy = [ "podman-compose-notes-root.target" ];
    };

    # Root service
    # When started, this will automatically create all resources and start
    # the containers. When stopped, this will teardown all resources.
    systemd.targets."podman-compose-notes-root" = {
      unitConfig = {
        Description = "Root target generated by compose2nix.";
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
}
