{
  description = "A Nix flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
    systems.url = "github:UnstoppableMango/nix-systems";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    mangopkgs = {
      url = "github:unmango/pkgs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.systems.follows = "systems";
      inputs.flake-parts.follows = "flake-parts";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    mynix = {
      url = "github:unstoppablemango/nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.gomod2nix.follows = "mangopkgs/gomod2nix";
      inputs.systems.follows = "systems";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = import inputs.systems;

      imports = with inputs; [
        systems.flakeModule
        treefmt-nix.flakeModule
        mynix.flakeModules.ci
      ];

      perSystem =
        {
          config,
          pkgs,
          system,
          ...
        }:
        {
          _module.args.pkgs = import inputs.nixpkgs {
            inherit system;
            overlays = with inputs; [
              mangopkgs.overlays.default
            ];
          };

          # The generated half of charts/gha-runner-scale-set, which `make chart-gha-runner-scale-set` copies
          # into the worktree and CI checks for drift.
          packages.gha-runner-scale-set = pkgs.callPackage ./charts/gha-runner-scale-set/package.nix { };

          # The flake source holds only tracked files, so an uncommitted new template fails too.
          checks.gha-runner-scale-set = pkgs.runCommand "gha-runner-scale-set-drift" { } ''
            diff -r ${config.packages.gha-runner-scale-set}/templates ${./charts/gha-runner-scale-set/templates}
            diff ${config.packages.gha-runner-scale-set}/values.yaml ${./charts/gha-runner-scale-set/values.yaml}
            touch $out
          '';

          ci.fixup = {
            steps = [
              # Renovate bumps the upstream version but cannot compute its source hash.
              "nix-update --flake gha-runner-scale-set --version=skip --override-filename charts/gha-runner-scale-set/upstream.nix"
              "make chart-gha-runner-scale-set"
            ];
            runtimeInputs = with pkgs; [
              gnumake
              nix-update
            ];
          };

          devShells.default = pkgs.mkShellNoCC {
            packages = with pkgs; [
              chart-releaser
              chart-testing
              direnv
              gnumake
              kubernetes-helm
              kind
              nixfmt
            ];
          };

          treefmt = {
            programs = {
              actionlint.enable = true;
              deadnix.enable = true;
              gofmt.enable = true;
              mdformat.enable = true;
              nixfmt.enable = true;
              statix.enable = true;
              zizmor.enable = true;
            };

            settings.global.excludes = [
              "charts/*/CHANGELOG.md"
              ".claude/**"
              ".codex/**"
              ".cursor/**"
              ".gemini/**"
              ".opencode/**"
              ".github/skills/**"
            ];
          };
        };
    };
}
