{
  description = "nekitdev infrastructure";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    flake-parts.url = "github:hercules-ci/flake-parts";

    default-systems.url = "github:nix-systems/default";

    terranix = {
      url = "github:terranix/terranix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      flake-parts,
      default-systems,
      terranix,
      ...
    }@inputs:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = import default-systems;

      perSystem =
        {
          lib,
          pkgs,
          system,
          ...
        }:
        let
          tofu = pkgs.opentofu.withPlugins (providers: [
            providers.cloudflare_cloudflare
            providers.hashicorp_random
          ]);

          config = terranix.lib.terranixConfiguration {
            inherit system;

            modules = [ ./config.nix ];
          };

          configOutput = "config.tf.json";

          secrets = "secrets/env.yaml";

          prepare = "set -euo pipefail";

          initName = "init";

          tofuBin = "${tofu}/bin/tofu";
          sopsBin = "${pkgs.sops}/bin/sops";

          ensureInit = ''
            ${tofuBin} ${initName} -input=false >/dev/null
          '';

          init = ''
            ${tofuBin} ${initName} -input=false "$@"
          '';

          call = command: ''
            ${ensureInit}

            ${tofuBin} ${command} "$@"
          '';

          switch = command: if command == initName then init else call command;

          encryption = ''
            key_provider "pbkdf2" "password" {
              passphrase = "$STATE_PASSWORD"
            }

            method "aes_gcm" "default" {
              keys = key_provider.pbkdf2.password
            }

            state {
              method = method.aes_gcm.default
              enforced = true
            }

            plan {
              method = method.aes_gcm.default
              enforced = true
            }
          '';

          tofuApp =
            command:
            let
              invoke = switch command;

              wrapped = pkgs.writeShellScript "tofu-${command}-wrapped" ''
                ${prepare}

                TF_ENCRYPTION=$(cat <<ENCRYPTION
                ${encryption}
                ENCRYPTION
                )

                export TF_ENCRYPTION

                ln -sf ${config} ${configOutput}

                ${invoke}
              '';

              quoted = ''
                ${wrapped} $(printf '%q ' "$@")
              '';

              exposed = pkgs.writeShellScript "tofu-${command}" ''
                ${prepare}

                exec ${sopsBin} exec-env ${secrets} "${quoted}"
              '';
            in
            {
              type = "app";
              program = toString exposed;
            };

          commands = [
            "init"
            "plan"
            "apply"
            "destroy"
            "output"
            "import"
            "state"
          ];
        in
        {
          apps = lib.genAttrs commands tofuApp;

          packages.config = config;

          devShells.default = pkgs.mkShell {
            packages = [
              tofu
              pkgs.sops
            ];
          };
        };
    };
}
