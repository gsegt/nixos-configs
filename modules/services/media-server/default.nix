{
  pkgs,
  lib,
  config,
  ...
}:

let
  data_dir = "${cfg.volumeDir}/data";
  media_dir = "${data_dir}/media";
  torrents_dir = "${data_dir}/torrents";
  uid = config.modules.base.uid;
  gid = config.modules.base.gid;
  timezone = config.modules.base.timeZone;
  bazarr_port = 6767;
  bazarr_volume_dir = "${cfg.volumeDir}/bazarr";
  bazarr_config_dir = "${bazarr_volume_dir}/config";
  clonarr_port = 6060;
  clonarr_volume_dir = "${cfg.volumeDir}/clonarr";
  clonarr_config_dir = "${clonarr_volume_dir}/config";
  filebrowser_port = 8282;
  filebrowser_subdomain = "filebrowser";
  filebrowser_uri = "${filebrowser_subdomain}.${config.modules.services.reverse-proxy.domain}";
  filebrowser_volume_dir = "${cfg.volumeDir}/filebrowser";
  filebrowser_config_dir = "${filebrowser_volume_dir}/config";
  filebrowser_database_dir = "${filebrowser_volume_dir}/database";
  gluetun_vpn_open_port = 47563;
  gluetun_volume_dir = "${cfg.volumeDir}/gluetun";
  gluetun_gluetun_dir = "${gluetun_volume_dir}/gluetun";
  jellyfin_port = 8096;
  jellyfin_subdomain = "jellyfin";
  jellyfin_uri = "${jellyfin_subdomain}.${config.modules.services.reverse-proxy.domain}";
  jellyfin_volume_dir = "${cfg.volumeDir}/jellyfin";
  jellyfin_config_dir = "${jellyfin_volume_dir}/config";
  prowlarr_port = 9696;
  prowlarr_volume_dir = "${cfg.volumeDir}/prowlarr";
  prowlarr_config_dir = "${prowlarr_volume_dir}/config";
  qbit_manage_port = 8181;
  qbit_manage_volume_dir = "${cfg.volumeDir}/qbit-manage";
  qbit_manage_config_dir = "${qbit_manage_volume_dir}/config";
  qbittorrent_port = 8080;
  qbittorrent_volume_dir = "${cfg.volumeDir}/qbittorrent";
  qbittorrent_config_dir = "${qbittorrent_volume_dir}/config";
  radarr_port = 7878;
  radarr_volume_dir = "${cfg.volumeDir}/radarr";
  radarr_config_dir = "${radarr_volume_dir}/config";
  seerr_port = 5055;
  seerr_subdomain = "seerr";
  seerr_uri = "${seerr_subdomain}.${config.modules.services.reverse-proxy.domain}";
  seerr_uid = 1000;
  seerr_gid = 1000;
  seerr_volume_dir = "${cfg.volumeDir}/seerr";
  seerr_config_dir = "${seerr_volume_dir}/config";
  sonarr_port = 8989;
  sonarr_volume_dir = "${cfg.volumeDir}/sonarr";
  sonarr_config_dir = "${sonarr_volume_dir}/config";
  utils = import ../../../utils;
  cfg = config.modules.services.media-server;
in
{
  imports = utils.importSubmodules { dir = ./.; };

  options.modules.services.media-server = {
    enable = lib.mkEnableOption "Whether to enable custom media server settings.";

    volumeDir = lib.mkOption {
      type = lib.types.path;
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets = {
      "media-server/gluetun/wireguard_addresses" = { };
      "media-server/gluetun/wireguard_preshared_key" = { };
      "media-server/gluetun/wireguard_private_key" = { };
    };
    sops.templates = {
      "media-server/gluetun.env" = {
        content = ''
          WIREGUARD_ADDRESSES=${config.sops.placeholder."media-server/gluetun/wireguard_addresses"}
          WIREGUARD_PRESHARED_KEY=${config.sops.placeholder."media-server/gluetun/wireguard_preshared_key"}
          WIREGUARD_PRIVATE_KEY=${config.sops.placeholder."media-server/gluetun/wireguard_private_key"}
        '';
        restartUnits = [ "podman-media-server-gluetun.service" ];
      };
    };

    # Each container unit creates its own folders below (preStart): tmpfiles
    # refuses to create paths owned by another user under volumeDir, which
    # the user owns ("unsafe path transition").
    systemd.tmpfiles.rules = [
      "d ${cfg.volumeDir} 0755 ${config.modules.base.userName} ${config.modules.base.groupName} - -"
    ];

    networking.firewall.allowedTCPPorts = [
      bazarr_port
      clonarr_port
      prowlarr_port
      qbit_manage_port
      qbittorrent_port
      radarr_port
      sonarr_port
    ];

    services.${config.modules.services.reverse-proxy.service} = {
      virtualHosts."${filebrowser_uri}".extraConfig = ''
        reverse_proxy localhost:${toString filebrowser_port}
      '';

      virtualHosts."${jellyfin_uri}".extraConfig = ''
        reverse_proxy localhost:${toString jellyfin_port}
      '';

      virtualHosts."${seerr_uri}".extraConfig = ''
        reverse_proxy localhost:${toString seerr_port}
      '';
    };

    modules.services.dyndns-ovh.subdomains = [
      filebrowser_subdomain
      jellyfin_subdomain
      seerr_subdomain
    ];

    # Containers
    virtualisation.oci-containers.containers."media-server-bazarr" = {
      image = "lscr.io/linuxserver/bazarr:v1.6.3-ls378@sha256:80949d78aac6b9b1fb7a242b480e74b0370a80be966fc14bdd2133ecd93098fa";
      environment = {
        "PGID" = toString gid;
        "PUID" = toString uid;
        "TZ" = timezone;
      };
      volumes = [
        "${bazarr_config_dir}:/config:rw"
        "${media_dir}:/data/media:rw"
      ];
      ports = [
        "${toString bazarr_port}:6767/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=bazarr"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-bazarr" = {
      preStart = ''
        for d in ${data_dir} ${media_dir} ${bazarr_volume_dir} ${bazarr_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-clonarr" = {
      image = "ghcr.io/prophetse7en/clonarr:v3.8.0@sha256:2507dd410a32a646af82ddcabc9212eee5438b3c3c19acf2808d1f00cef55b07";
      environment = {
        "PGID" = toString gid;
        "PUID" = toString uid;
        "TZ" = timezone;
      };
      volumes = [
        "${clonarr_config_dir}:/config:rw"
      ];
      ports = [
        "${toString clonarr_port}:6060/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=clonarr"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-clonarr" = {
      preStart = ''
        for d in ${clonarr_volume_dir} ${clonarr_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-filebrowser" = {
      image = "docker.io/filebrowser/filebrowser:v2.63.23-s6@sha256:ee4ac79e52966a5f6247f99c7d667c1debfb277a3a61ab829f505aa8f4c74b21";
      environment = {
        "PGID" = toString gid;
        "PUID" = toString uid;
      };
      volumes = [
        "${media_dir}:/srv:rw"
        "${filebrowser_config_dir}:/config:rw"
        "${filebrowser_database_dir}:/database:rw"
      ];
      ports = [
        "${toString filebrowser_port}:80/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=filebrowser"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-filebrowser" = {
      preStart = ''
        for d in ${data_dir} ${media_dir} ${filebrowser_volume_dir} ${filebrowser_config_dir} ${filebrowser_database_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-gluetun" = {
      image = "docker.io/qmcgaw/gluetun:v3.41.4@sha256:b395fc6795b153dbbbee49e30a44b3684dc111e924d4ccdf0b48d9c42a40a3f6";
      environment = {
        "FIREWALL_VPN_INPUT_PORTS" = toString gluetun_vpn_open_port;
        "PGID" = toString gid;
        "PUID" = toString uid;
        "SERVER_COUNTRIES" = "Netherlands";
        "TZ" = timezone;
        "UPDATER_PERIOD" = "480h";
        "VPN_SERVICE_PROVIDER" = "airvpn";
        "VPN_TYPE" = "wireguard";
      };
      environmentFiles = [
        config.sops.templates."media-server/gluetun.env".path
      ];
      volumes = [
        "${gluetun_gluetun_dir}:/gluetun:rw"
      ];
      ports = [
        "${toString qbittorrent_port}:${toString qbittorrent_port}/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--cap-add=NET_ADMIN"
        "--cap-add=NET_RAW"
        "--device=/dev/net/tun:/dev/net/tun:rwm"
        "--network-alias=gluetun"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-gluetun" = {
      preStart = ''
        for d in ${gluetun_volume_dir} ${gluetun_gluetun_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-jellyfin" = {
      image = "lscr.io/linuxserver/jellyfin:12.4ubu2604-ls65@sha256:fde80fd0b765cc26d60ae1d61ad33c486c04c76a2f1bce0eb9abacd1febf4448";
      environment = {
        "DOCKER_MODS" =
          "linuxserver/mods:jellyfin-opencl-intel@sha256:19d78f684268e17caefe7f2d062835d4ea8c79f409b8bd2ec26812c45e1778bb";
        "PGID" = toString gid;
        "PUID" = toString uid;
        "TZ" = timezone;
      };
      volumes = [
        "${jellyfin_config_dir}:/config:rw"
        "${media_dir}:/data/media:rw"
      ];
      ports = [
        "${toString jellyfin_port}:8096/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--device=/dev/dri:/dev/dri:rwm"
        "--network-alias=jellyfin"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-jellyfin" = {
      preStart = ''
        for d in ${data_dir} ${media_dir} ${jellyfin_volume_dir} ${jellyfin_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-prowlarr" = {
      image = "lscr.io/linuxserver/prowlarr:3.2.1.5871-ls174@sha256:e89b1e7cabe90c1764742170febaaf01bb8feb2e59c1bbcdb76a3db20fd33c3f";
      environment = {
        "PGID" = toString gid;
        "PUID" = toString uid;
        "TZ" = timezone;
      };
      volumes = [
        "${prowlarr_config_dir}:/config:rw"
      ];
      ports = [
        "${toString prowlarr_port}:9696/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=prowlarr"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-prowlarr" = {
      preStart = ''
        for d in ${prowlarr_volume_dir} ${prowlarr_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-qbit-manage" = {
      image = "ghcr.io/stuffanthings/qbit_manage:develop@sha256:9d2525459110dd3e410b374474128443346a71d2cabe4cc1751f6c010d50d9a6";
      environment = {
        "PGID" = toString gid;
        "PUID" = toString uid;
        # Bind to all interfaces: qbit_manage only defaults to 0.0.0.0 when it detects Docker, which fails under podman, so it listens on loopback.
        "QBT_HOST" = "0.0.0.0";
        "QBT_PORT" = "${toString qbit_manage_port}";
        "QBT_WEB_SERVER" = "true";
        "TZ" = timezone;
      };
      volumes = [
        "${torrents_dir}:/data/torrents:rw"
        "${qbit_manage_config_dir}:/config:rw"
        "${qbittorrent_volume_dir}:/qbittorrent:ro"
      ];
      ports = [
        "${toString qbit_manage_port}:${toString qbit_manage_port}/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=qbit-manage"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-qbit-manage" = {
      preStart = ''
        for d in ${data_dir} ${torrents_dir} ${qbit_manage_volume_dir} ${qbit_manage_config_dir} ${qbittorrent_volume_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-qbittorrent" = {
      image = "lscr.io/linuxserver/qbittorrent:5.3.2_v2.1.3-ls497@sha256:5f60c84225b8798b5e5d80773b5f9788858062ae925984be76718bea912f32a7";
      environment = {
        "DOCKER_MODS" =
          "ghcr.io/vuetorrent/vuetorrent-lsio-mod:latest@sha256:ce51d4b68a8dfa524f51fb93a7f334a248d65f32c04a953cd554c9af60c10b6f";
        "PGID" = toString gid;
        "PUID" = toString uid;
        "TORRENTING_PORT" = toString gluetun_vpn_open_port;
        "TZ" = timezone;
        "WEBUI_PORT" = toString qbittorrent_port;
      };
      volumes = [
        "${torrents_dir}:/data/torrents:rw"
        "${qbittorrent_config_dir}:/config:rw"
      ];
      dependsOn = [
        "media-server-gluetun"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network=container:media-server-gluetun"
      ];
    };
    systemd.services."podman-media-server-qbittorrent" = {
      preStart = ''
        for d in ${data_dir} ${torrents_dir} ${qbittorrent_volume_dir} ${qbittorrent_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-radarr" = {
      image = "lscr.io/linuxserver/radarr:7.1.2.11103-ls332@sha256:70ac2568d013c5dbdd19c4d44096aa21bf6bd4f72df1c0acbb5a032074b3ca3d";
      environment = {
        "PGID" = toString gid;
        "PUID" = toString uid;
        "TZ" = timezone;
      };
      volumes = [
        "${data_dir}:/data:rw"
        "${radarr_config_dir}:/config:rw"
      ];
      ports = [
        "${toString radarr_port}:7878/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=radarr"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-radarr" = {
      preStart = ''
        for d in ${data_dir} ${radarr_volume_dir} ${radarr_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-seerr" = {
      image = "docker.io/seerr/seerr:v3.5.2@sha256:aadee014b40e28cf9aa4928bc9d1183a6eb08f8c44d543cddc9efdcb16549be2";
      environment = {
        "TZ" = timezone;
      };
      volumes = [
        "${seerr_config_dir}:/app/config:rw"
      ];
      ports = [
        "${toString seerr_port}:5055/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=seerr"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-seerr" = {
      preStart = ''
        for d in ${seerr_volume_dir} ${seerr_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString seerr_uid} -g ${toString seerr_gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };
    virtualisation.oci-containers.containers."media-server-sonarr" = {
      image = "lscr.io/linuxserver/sonarr:4.0.20.3014-ls11@sha256:d6bac2bcea29983e4588289bfcea8264639a7f2fce5d2a71af2c4283c15e9293";
      environment = {
        "PGID" = toString gid;
        "PUID" = toString uid;
        "TZ" = timezone;
      };
      volumes = [
        "${data_dir}:/data:rw"
        "${sonarr_config_dir}:/config:rw"
      ];
      ports = [
        "${toString sonarr_port}:8989/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=sonarr"
        "--network=media-server"
      ];
    };
    systemd.services."podman-media-server-sonarr" = {
      preStart = ''
        for d in ${data_dir} ${sonarr_volume_dir} ${sonarr_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString uid} -g ${toString gid} "$d"
        done
      '';
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      after = [
        "podman-network-media-server.service"
      ];
      requires = [
        "podman-network-media-server.service"
      ];
      partOf = [
        "podman-compose-media-server-root.target"
      ];
      wantedBy = [
        "podman-compose-media-server-root.target"
      ];
    };

    # Networks
    systemd.services."podman-network-media-server" = {
      path = [ pkgs.podman ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStop = "${pkgs.podman}/bin/podman network rm -f media-server";
      };
      script = ''
        podman network inspect media-server || podman network create media-server
      '';
      partOf = [ "podman-compose-media-server-root.target" ];
      wantedBy = [ "podman-compose-media-server-root.target" ];
    };

    # Root service
    # When started, this will automatically create all resources and start
    # the containers. When stopped, this will teardown all resources.
    systemd.targets."podman-compose-media-server-root" = {
      unitConfig = {
        Description = "Root target generated by compose2nix.";
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
}
