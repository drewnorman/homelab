{
  description = "homelab NixOS configuration managed with deploy-rs";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    # Keep Server and Web together on 12.4 for LDAP role persistence and orphan-row fixes.
    nixpkgs-jellyfin.url = "github:NixOS/nixpkgs/2786a2a72088ecf32aea5b3ec52099e6a7cff78f";

    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-jellyfin,
      deploy-rs,
      sops-nix,
      ...
    }:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      pkgs = import nixpkgs { inherit system; };
      deployPkgs = import nixpkgs {
        inherit system;
        overlays = [
          deploy-rs.overlays.default
          (_final: previous: {
            deploy-rs = {
              inherit (pkgs) deploy-rs;
              lib = previous.deploy-rs.lib;
            };
          })
        ];
      };
      jellyfinPackages = import ./hosts/core/jellyfin-packages.nix {
        inherit pkgs;
        pkgsJellyfin = import nixpkgs-jellyfin { inherit system; };
      };
      lldapPasswordHelper = pkgs.callPackage ./modules/lldap-password-helper.nix { };
      privateNetworkPath = builtins.getEnv "HOMELAB_NETWORK_CONFIG";
      networkConfig = builtins.fromJSON (
        builtins.readFile (
          if privateNetworkPath == "" then ./lib/household-network.example.json else privateNetworkPath
        )
      );
      deployment = builtins.fromJSON (
        builtins.readFile (
          if privateNetworkPath == "" then
            ./lib/deployment.example.json
          else
            builtins.dirOf privateNetworkPath + "/deployment.json"
        )
      );
      coreSettings = import ./hosts/core/settings.nix { inherit lib deployment; };
      hosts = import ./lib/hosts.nix networkConfig;
      deployCli = pkgs.writeShellApplication {
        name = "deploy";
        runtimeInputs = [
          pkgs.nixVersions.nix_2_30
          pkgs.deploy-rs
        ];
        text = ''
          exec ${pkgs.deploy-rs}/bin/deploy "$@"
        '';
      };

      deployCore =
        name: node:
        pkgs.writeShellApplication {
          inherit name;
          runtimeInputs = [
            deployCli
            pkgs.coreutils
          ];
          text = ''
            config_path="''${HOMELAB_NETWORK_CONFIG:-../.secrets/household-network.json}"
            if [ ! -f "$config_path" ] || [ ! -r "$config_path" ]; then
              echo "Set HOMELAB_NETWORK_CONFIG to a readable private household network JSON file." >&2
              exit 1
            fi
            HOMELAB_NETWORK_CONFIG="$(realpath -- "$config_path")"
            deployment="$(dirname -- "$HOMELAB_NETWORK_CONFIG")/deployment.json"
            if [ ! -r "$deployment" ]; then
              echo "Missing deployment.json next to the private network configuration." >&2
              exit 1
            fi
            export HOMELAB_NETWORK_CONFIG
            exec deploy "$@" .#${node} -- --impure
          '';
        };

      mkVmHost =
        name: extraModules:
        lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit deployment coreSettings;
            inherit jellyfinPackages;
            hostMeta = hosts.${name};
          };
          modules = [
            sops-nix.nixosModules.sops
            ./modules/vm-common.nix
            ./modules/lldap-provision.nix
            ./hosts/${name}
          ]
          ++ extraModules;
        };

      # Build a deploy-rs node for a named host.
      mkNode = name: sshHost: {
        hostname = sshHost;
        profiles.system = {
          sshUser = "root";
          magicRollback = true;
          path = deployPkgs.deploy-rs.lib.activate.nixos self.nixosConfigurations.${name};
        };
      };

    in
    {
      nixosConfigurations = {
        core = mkVmHost "core" [ ];
      };

      deploy.nodes = {
        core = mkNode "core" hosts.core.sshHost;
        core-tailscale = mkNode "core" hosts.core.tailscaleSshHost;
      };

      packages.${system} = {
        proxmox-template =
          (lib.nixosSystem {
            inherit system;
            modules = [ ./images/proxmox-template.nix ];
          }).config.system.build.images.proxmox;

        # Use the nixpkgs build so the deploy CLI comes from cache.nixos.org.
        # Keep the deploy-rs input above for its activation library and checks.
        deploy-rs = deployCli;

        deploy-core = deployCore "deploy-core" "core";
        deploy-core-tailscale = deployCore "deploy-core-tailscale" "core-tailscale";
      };

      apps.${system} = {
        deploy-core = {
          type = "app";
          meta.description = "Deploy lab-core over the LAN";
          program = "${self.packages.${system}.deploy-core}/bin/deploy-core";
        };

        deploy-core-tailscale = {
          type = "app";
          meta.description = "Deploy lab-core over Tailscale";
          program = "${self.packages.${system}.deploy-core-tailscale}/bin/deploy-core-tailscale";
        };
      };

      checks.${system} = (deploy-rs.lib.${system}.deployChecks self.deploy) // {
        bazarr-config =
          pkgs.runCommand "bazarr-config-test"
            {
              nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.pyyaml ])) ];
            }
            ''
              BAZARR_CONFIG_MODULE=${./modules/bazarr-config.py} \
                python3 ${./modules/test-bazarr-config.py}
              touch $out
            '';
        jellyfin-ldap-config =
          pkgs.runCommand "jellyfin-ldap-config-test"
            {
              nativeBuildInputs = [ pkgs.python3 ];
            }
            ''
              JELLYFIN_LDAP_CONFIG_MODULE=${./modules/jellyfin-ldap-config.py} \
                python3 ${./modules/test-jellyfin-ldap-config.py}
              touch $out
            '';
        jellyfin-subtitles = pkgs.runCommand "jellyfin-subtitles-test" { } ''
          ${pkgs.nodejs}/bin/node ${./modules/test-jellyfin-subtitles.mjs} \
            ${./modules/jellyfin-subtitles.mjs} \
            ${jellyfinPackages.webRoot} ${jellyfinPackages.subtitleWeb}
          touch $out
        '';
        jellyfin =
          let
            nginx = self.nixosConfigurations.core.config.services.nginx;
            host = nginx.virtualHosts."jellyfin.${deployment.domain}";
          in
          assert builtins.elem "watch.${deployment.domain}" host.serverAliases;
          assert host.locations."/".proxyWebsockets;
          pkgs.runCommand "jellyfin-test"
            {
              nativeBuildInputs = [
                pkgs.python3
                pkgs.lldap
                jellyfinPackages.server
                nginx.package
              ];
              proxyConfig = host.locations."/".extraConfig;
              plugins = builtins.toJSON {
                ${jellyfinPackages.ldapDir} = jellyfinPackages.ldapZip;
                ${jellyfinPackages.enhancedDir} = jellyfinPackages.enhancedZip;
              };
              renderer = ./modules/jellyfin-ldap-config.py;
              provision = ./modules/lldap-provision.py;
              passwordHelper = "${lldapPasswordHelper}/bin/lldap_set_password";
            }
            ''
              python3 ${./modules/test-jellyfin.py}
              touch $out
            '';
        seerr-jellyfin-auth =
          let
            seerr = self.nixosConfigurations.core.config.services.seerr.package;
          in
          pkgs.runCommand "seerr-jellyfin-auth-test" { } ''
            CONFIG_DIRECTORY="$PWD" ${pkgs.nodejs_22}/bin/node \
              ${./modules/test-seerr-jellyfin-auth.mjs} ${seerr}/share/dist/index.js
            touch $out
          '';
        lldap-provision =
          pkgs.runCommand "lldap-provision-test"
            {
              nativeBuildInputs = [ pkgs.python3 ];
            }
            ''
              LLDAP_PROVISION_MODULE=${./modules/lldap-provision.py} \
                python3 ${./modules/test-lldap-provision.py}
              touch $out
            '';
        lldap-password = pkgs.runCommand "lldap-password-test" { } ''
          ${pkgs.python3}/bin/python3 ${./modules/test-lldap-password.py} \
            ${pkgs.lldap}/bin/lldap \
            ${./modules/lldap-provision.py} \
            ${lldapPasswordHelper}/bin/lldap_set_password
          touch $out
        '';
        service-memory =
          pkgs.runCommand "service-memory-test"
            {
              nativeBuildInputs = [ pkgs.python3 ];
            }
            ''
              SERVICE_MEMORY_MODULE=${./modules/service-memory.py} \
                python3 ${./modules/test-service-memory.py}
              touch $out
            '';
        open-webui-headers =
          let
            services = self.nixosConfigurations.core.config.services;
            inherit (services) nginx;
            aiHost = "ai.${deployment.domain}";
            locations = nginx.virtualHosts.${aiHost}.locations;
            access = services.authelia.instances.main.settings.access_control;
          in
          # The test backend models this admission rule before nginx selects a role.
          assert access.default_policy == "deny";
          assert
            (lib.filter (rule: rule.domain == aiHost) access.rules) == [
              {
                domain = aiHost;
                policy = "one_factor";
                subject = [ "group:ai_users" ];
              }
            ];
          pkgs.runCommand "open-webui-headers-test"
            {
              nativeBuildInputs = [
                nginx.package
                pkgs.python3
              ];
              httpConfig = nginx.appendHttpConfig;
              authConfig = locations."/authelia".extraConfig;
              proxyConfig = locations."/".extraConfig;
            }
            ''
              python3 ${./modules/test-open-webui-headers.py}
              touch $out
            '';
        openai-policy-gateway =
          pkgs.runCommand "openai-policy-gateway-test"
            {
              nativeBuildInputs = [ pkgs.python3 ];
            }
            ''
              OPENAI_POLICY_GATEWAY_MODULE=${./modules/openai-policy-gateway.py} \
                python3 ${./modules/test-openai-policy-gateway.py}
              touch $out
            '';
      };
    };
}
