{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.lldap;
  prov = cfg.provision;
  passwordHelper = pkgs.callPackage ./lldap-password-helper.nix { };

  # Only the systemd unit needs to supply the household password paths.
  usersForJson = map (
    u: removeAttrs u [ "passwordFile" ] // { hasPassword = u.passwordFile != null; }
  ) prov.users;

  desiredStateFile = pkgs.writeText "lldap-desired-state.json" (
    builtins.toJSON {
      users = usersForJson;
      inherit (prov) groups;
    }
  );

  # Each user that has a passwordFile gets an entry in this env-var map so the
  # script can read the files at runtime.
  # Format: LLDAP_PASS_<USERNAME_UPPERCASED>=<path>
  passwordEnv = lib.listToAttrs (
    lib.concatMap (
      u:
      lib.optional (u.passwordFile != null) {
        name = "LLDAP_PASS_${lib.toUpper (builtins.replaceStrings [ "-" ] [ "_" ] u.username)}";
        value = u.passwordFile;
      }
    ) prov.users
  );

  provisionScript = pkgs.writeShellScriptBin "lldap-provision" ''
    exec ${pkgs.python3}/bin/python3 ${./lldap-provision.py} \
      --url http://127.0.0.1:${toString cfg.settings.http_port} \
      --desired ${desiredStateFile} \
      --admin-password-file ${lib.escapeShellArg prov.adminPasswordFile} \
      --set-password ${passwordHelper}/bin/lldap_set_password "$@"
  '';

in
{
  options.services.lldap.provision = {
    enable = lib.mkEnableOption "declarative LLDAP user/group provisioning";

    adminPasswordFile = lib.mkOption {
      type = lib.types.str;
      description = "Path to a file containing the LLDAP admin password.";
    };

    users = lib.mkOption {
      default = [ ];
      description = ''
        Declarative LLDAP users. Users are created on first deploy; never
        deleted. Passwords are set/updated on every deploy when passwordFile
        is provided — the sops secret is always the source of truth.
      '';
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            username = lib.mkOption { type = lib.types.str; };
            email = lib.mkOption { type = lib.types.str; };
            displayName = lib.mkOption {
              type = lib.types.str;
              default = "";
            };
            groups = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
            passwordFile = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = ''
                Path to a file containing this user's plaintext password
                (typically a sops secret). The provisioner synchronizes
                this password on every --apply and skips it during --verify.
                If null, the user is created without a password (login disabled
                until set manually in the LLDAP UI).
              '';
            };
          };
        }
      );
    };

    groups = lib.mkOption {
      default = [ ];
      description = "Declarative LLDAP groups. Groups are created; never deleted.";
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption { type = lib.types.str; };
            requiredForStartup = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Fail dependent services on reconciliation errors for this group.";
            };
            exactMembership = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Report undeclared members during verification without removing them.";
            };
            displayName = lib.mkOption {
              type = lib.types.str;
              default = "";
            };
          };
        }
      );
    };
  };

  config = lib.mkIf (cfg.enable && prov.enable) {
    # The same closure can verify directory state before a system switch.
    system.build.lldapProvision = provisionScript;
    systemd.services.lldap-provision = {
      description = "Declarative LLDAP user/group provisioning";
      after = [ "lldap.service" ];
      bindsTo = [ "lldap.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${provisionScript}/bin/lldap-provision --apply";
        Environment = lib.mapAttrsToList (k: v: "${k}=${v}") passwordEnv;
      };
    };
  };
}
