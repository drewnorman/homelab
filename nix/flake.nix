{
  description = "homelab NixOS configuration managed with deploy-rs";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    # Jellyfin LDAP auth currently hangs on newer 10.11 builds; pin to 10.11.2.
    nixpkgs-jellyfin.url = "github:NixOS/nixpkgs/a563ddee940a08599b5401e5415479fcd5a1ce7f";

    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-generators = {
      url = "github:nix-community/nixos-generators";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    impermanence.url = "github:nix-community/impermanence";
  };

  outputs = { self, nixpkgs, nixpkgs-jellyfin, deploy-rs, sops-nix, nixos-generators, impermanence, ... }:
    let
      system = "x86_64-linux";
      lib    = nixpkgs.lib;
      pkgs   = import nixpkgs { inherit system; };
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
      pkgsJellyfin = import nixpkgs-jellyfin { inherit system; };
      privateNetworkPath = builtins.getEnv "HOMELAB_NETWORK_CONFIG";
      networkConfig = builtins.fromJSON (builtins.readFile (
        if privateNetworkPath == "" then ./lib/household-network.example.json else privateNetworkPath
      ));
      hosts = import ./lib/hosts.nix networkConfig;
      deployCli = pkgs.writeShellApplication {
        name = "deploy";
        runtimeInputs = [ pkgs.nixVersions.nix_2_30 pkgs.deploy-rs ];
        text = ''
          exec ${pkgs.deploy-rs}/bin/deploy "$@"
        '';
      };

      deployCore = name: node: pkgs.writeShellApplication {
        inherit name;
        runtimeInputs = [ deployCli pkgs.coreutils ];
        text = ''
          config_path="''${HOMELAB_NETWORK_CONFIG:-../.secrets/household-network.json}"
          if [ ! -f "$config_path" ] || [ ! -r "$config_path" ]; then
            echo "Set HOMELAB_NETWORK_CONFIG to a readable private household network JSON file." >&2
            exit 1
          fi
          HOMELAB_NETWORK_CONFIG="$(realpath -- "$config_path")"
          export HOMELAB_NETWORK_CONFIG
          exec deploy "$@" .#${node} -- --impure
        '';
      };

      # SSH public key injected into lab-core. Must match terraform ssh_public_key.
      sshAuthorizedKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBty1Aq+Be79tfzubhT7B+jlcZ1xWfWLIszbItuWveAf drew@x1c-g9"
      ];

      mkVmHost = name: extraModules:
        lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit sshAuthorizedKeys;
            inherit pkgsJellyfin;
            hostMeta  = hosts.${name};
            flakeAttr = name;
          };
          modules = [
            sops-nix.nixosModules.sops
            ./modules/vm-common.nix
            ./modules/lldap-provision.nix
            ./hosts/${name}
          ] ++ extraModules;
        };

      # Build a deploy-rs node for a named host.
      mkNode = name: sshHost: {
        hostname = sshHost;
        profiles.system = {
          sshUser       = "root";
          magicRollback = true;
          path = deployPkgs.deploy-rs.lib.activate.nixos self.nixosConfigurations.${name};
        };
      };

    in {
      nixosConfigurations = {
        core = mkVmHost "core" [];
      };

      deploy.nodes = {
        core = mkNode "core" hosts.core.sshHost;
        core-tailscale = mkNode "core" hosts.core.tailscaleSshHost;
      };

      packages.${system} = {
        proxmox-template = nixos-generators.nixosGenerate {
          inherit system;
          format = "proxmox";
          modules = [
            ./images/proxmox-template.nix
          ];
        };

        # Use the nixpkgs build so the deploy CLI comes from cache.nixos.org.
        # Keep the deploy-rs input above for its activation library and checks.
        deploy-rs = deployCli;

        deploy-core = deployCore "deploy-core" "core";
        deploy-core-tailscale = deployCore "deploy-core-tailscale" "core-tailscale";
      };

      apps.${system} = {
        deploy-core = {
          type = "app";
          program = "${self.packages.${system}.deploy-core}/bin/deploy-core";
        };

        deploy-core-tailscale = {
          type = "app";
          program = "${self.packages.${system}.deploy-core-tailscale}/bin/deploy-core-tailscale";
        };
      };

      # deploy-rs schema checks — run with `nix flake check`
      checks = lib.recursiveUpdate (builtins.mapAttrs
        (_system: deployLib: deployLib.deployChecks self.deploy)
        deploy-rs.lib) {
          ${system} = {
            jellyfin-ldap-config = pkgs.runCommand "jellyfin-ldap-config-test" {
              nativeBuildInputs = [ pkgs.python3 ];
            } ''
              JELLYFIN_LDAP_CONFIG_MODULE=${./modules/jellyfin-ldap-config.py} \
                python3 ${./modules/test-jellyfin-ldap-config.py}
              touch $out
            '';
            openai-policy-gateway = pkgs.runCommand "openai-policy-gateway-test" {
              nativeBuildInputs = [ pkgs.python3 ];
            } ''
              OPENAI_POLICY_GATEWAY_MODULE=${./modules/openai-policy-gateway.py} \
                python3 ${./modules/test-openai-policy-gateway.py}
              touch $out
            '';
          };
        };
    };
}
