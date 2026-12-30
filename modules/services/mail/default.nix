{ lib, config, ... }:

let
  cfg = config.modules.services.mail;
in
{
  options.modules.services.mail = {
    enable = lib.mkEnableOption "Whether to enable custom mail settings.";
  };

  config = lib.mkIf cfg.enable {
    sops.secrets."mail/msmtp/password" = {
      mode = "0444";
    };

    programs.msmtp = {
      enable = true;
      accounts.default = {
        auth = true;
        from = "sysadmin@${config.modules.services.reverse-proxy.domain}";
        user = "mail@${config.modules.services.reverse-proxy.domain}";
        host = "smtp.mail.ovh.net";
        tls = true;
        port = 587;
        passwordeval = "cat ${config.sops.secrets."mail/msmtp/password".path}";
      };
    };
  };
}
