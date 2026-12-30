{
  pkgs,
  lib,
  config,
  ...
}:

let
  service = "home-automation";
  # Keep in sync with external_url in home-assistant/configuration.yaml
  subdomain = "home";
  uri = "${subdomain}.${config.modules.services.reverse-proxy.domain}";
  home_assistant_ref_dir = "/etc/nixos/modules/services/${service}/home-assistant";
  home_assistant_volume_dir = "${cfg.volumeDir}/home-assistant";
  home_assistant_config_dir = "${home_assistant_volume_dir}/config";
  home_assistant_uid = 0;
  home_assistant_gid = 0;
  home_assistant_port = 8123;
  myelectricaldata_volume_dir = "${cfg.volumeDir}/myelectricaldata";
  myelectricaldata_data_dir = "${myelectricaldata_volume_dir}/data";
  myelectricaldata_uid = 0;
  myelectricaldata_gid = 0;
  myelectricaldata_port = 8100;
  # Pinned so Home Assistant can trust the reverse proxy, which reaches the
  # container from this network's gateway. Keep in sync with the trusted
  # proxies in Settings → System → Network.
  subnet = "10.89.100.0/24";
  # The statistics are named after the meter number (PDL), which stays out of
  # this repo: sops fills it in when the secrets are installed.
  withMeterNumber = file: {
    content =
      builtins.replaceStrings [ "@PDL@" ] [ config.sops.placeholder."home-automation/linky/pdl" ]
        (builtins.readFile file);
    restartUnits = [ "podman-home-automation-home-assistant.service" ];
  };
  cfg = config.modules.services.${service};
in
{
  options.modules.services.${service} = {
    enable = lib.mkEnableOption "Whether to enable custom ${service} settings.";

    volumeDir = lib.mkOption {
      type = lib.types.path;
    };

    electricitySubscription = lib.mkOption {
      type = lib.types.attrsOf lib.types.numbers.positive;
      example = {
        "2026-08-01" = 15.80;
      };
      description = "EDF Tempo subscription in EUR per month, tax included, by the day each price came into force.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets = {
      # All described in myelectricaldata/README.md
      "home-automation/home-assistant/ntfy_token" = { };
      # Meter number (14 digits)
      "home-automation/linky/pdl" = { };
      "home-automation/myelectricaldata/client_id" = { };
      "home-automation/myelectricaldata/client_secret" = { };
      "home-automation/myelectricaldata/secret_key" = { };
    };
    sops.templates = {
      "home-automation/home-assistant.env" = {
        content = ''
          NTFY_AUTHORIZATION=Bearer ${config.sops.placeholder."home-automation/home-assistant/ntfy_token"}
        '';
        restartUnits = [ "podman-home-automation-home-assistant.service" ];
      };
      "home-automation/myelectricaldata.env" = {
        content = ''
          MED_CLIENT_ID=${config.sops.placeholder."home-automation/myelectricaldata/client_id"}
          MED_CLIENT_SECRET=${config.sops.placeholder."home-automation/myelectricaldata/client_secret"}
          SECRET_KEY=${config.sops.placeholder."home-automation/myelectricaldata/secret_key"}
        '';
        restartUnits = [ "podman-home-automation-myelectricaldata.service" ];
      };
      "home-automation/dashboards/energy-costs.yaml" =
        withMeterNumber ./home-assistant/dashboards/energy-costs.yaml;
      "home-automation/packages/energy.yaml" = withMeterNumber ./home-assistant/packages/energy.yaml;
    };

    # Each container unit creates its own folders below (preStart): tmpfiles
    # refuses to create paths owned by another user under volumeDir, which
    # the user owns ("unsafe path transition").
    systemd.tmpfiles.rules = [
      "d ${cfg.volumeDir} 0755 ${config.modules.base.userName} ${config.modules.base.groupName} - -"
    ];

    services.${config.modules.services.reverse-proxy.service} = {
      virtualHosts."${uri}".extraConfig = ''
        reverse_proxy localhost:${toString home_assistant_port}
      '';
    };

    modules.services.dyndns-ovh.subdomains = [ subdomain ];

    # Containers
    virtualisation.oci-containers.containers."home-automation-home-assistant" = {
      image = "ghcr.io/home-assistant/home-assistant:2026.12.4@sha256:c3df3045f5b54ba0d889fe0f584284fb0c0feb249e2cfd93c1908e831d6cbfea";
      environment = {
        "ELECTRICITY_SUBSCRIPTION" = builtins.toJSON cfg.electricitySubscription;
        "TZ" = config.time.timeZone;
      };
      environmentFiles = [
        config.sops.templates."home-automation/home-assistant.env".path
      ];
      volumes = [
        "${home_assistant_config_dir}:/config:rw"
        "${home_assistant_ref_dir}/configuration.yaml:/config/configuration.yaml:ro"
        "${
          config.sops.templates."home-automation/dashboards/energy-costs.yaml".path
        }:/config/dashboards/energy-costs.yaml:ro"
        "${
          config.sops.templates."home-automation/packages/energy.yaml".path
        }:/config/packages/energy.yaml:ro"
      ];
      ports = [
        "${toString home_assistant_port}:8123/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=home-assistant"
        "--network=home-automation"
      ];
    };
    systemd.services."podman-home-automation-home-assistant" = {
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      unitConfig.Description = "Container home-automation-home-assistant generated by compose2nix.";
      # Reload config on switch (it is bind-mounted, not copied)
      restartTriggers = [ ./home-assistant ];
      # Home Assistant runs as root inside the container. configuration.yaml
      # includes these files, which the UI editors write; without them it
      # starts in recovery mode. Only created when missing, never overwritten.
      preStart = ''
        for d in ${home_assistant_volume_dir} ${home_assistant_config_dir}; do
          [ -d "$d" ] || install -d -m 0755 -o ${toString home_assistant_uid} -g ${toString home_assistant_gid} "$d"
        done
        [ -e ${home_assistant_config_dir}/automations.yaml ] || echo '[]' > ${home_assistant_config_dir}/automations.yaml
        for f in scripts scenes; do
          [ -e ${home_assistant_config_dir}/$f.yaml ] || : > ${home_assistant_config_dir}/$f.yaml
        done
      '';
      after = [
        "podman-network-home-automation.service"
      ];
      requires = [
        "podman-network-home-automation.service"
      ];
      partOf = [
        "podman-compose-home-automation-root.target"
      ];
      wantedBy = [
        "podman-compose-home-automation-root.target"
      ];
    };

    # Consumption from Enedis and its Tempo cost, written to Home Assistant's
    # statistics. Its web page has no login and holds a Home Assistant token, so
    # it only listens on the server itself: open it through an SSH tunnel (see
    # myelectricaldata/README.md).
    virtualisation.oci-containers.containers."home-automation-myelectricaldata" = {
      image = "ghcr.io/myelectricaldata/myelectricaldata_new/client:2.68.4@sha256:30112835323b76db31595ff1c89a9b0780b0f2a07c6712a42eae64b1414a13f5";
      environment = {
        "TZ" = config.time.timeZone;
      };
      environmentFiles = [
        config.sops.templates."home-automation/myelectricaldata.env".path
      ];
      volumes = [
        "${myelectricaldata_data_dir}:/app/data:rw"
      ];
      ports = [
        "127.0.0.1:${toString myelectricaldata_port}:80/tcp"
      ];
      log-driver = "journald";
      extraOptions = [
        "--network-alias=myelectricaldata"
        "--network=home-automation"
      ];
    };
    systemd.services."podman-home-automation-myelectricaldata" = {
      serviceConfig = {
        Restart = lib.mkOverride 90 "always";
      };
      unitConfig.Description = "Container home-automation-myelectricaldata generated by compose2nix.";
      preStart = ''
        # Its database holds the Home Assistant token: root only
        for d in ${myelectricaldata_volume_dir} ${myelectricaldata_data_dir}; do
          [ -d "$d" ] || install -d -m 0700 -o ${toString myelectricaldata_uid} -g ${toString myelectricaldata_gid} "$d"
        done
      '';
      after = [
        "podman-network-home-automation.service"
      ];
      requires = [
        "podman-network-home-automation.service"
      ];
      partOf = [
        "podman-compose-home-automation-root.target"
      ];
      wantedBy = [
        "podman-compose-home-automation-root.target"
      ];
    };

    # Networks
    systemd.services."podman-network-home-automation" = {
      unitConfig.Description = "Network home-automation generated by compose2nix.";
      path = [ pkgs.podman ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStop = "${pkgs.podman}/bin/podman network rm -f home-automation";
      };
      script = ''
        podman network inspect home-automation || podman network create home-automation --subnet=${subnet}
      '';
      partOf = [ "podman-compose-home-automation-root.target" ];
      wantedBy = [ "podman-compose-home-automation-root.target" ];
    };

    # Root service
    # When started, this will automatically create all resources and start
    # the containers. When stopped, this will teardown all resources.
    systemd.targets."podman-compose-home-automation-root" = {
      unitConfig = {
        Description = "Root target generated by compose2nix.";
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
}
