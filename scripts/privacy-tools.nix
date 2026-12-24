let
  pkgs = import ./pkgs.nix;
in
[
  pkgs.gitleaks
  pkgs.sops
  pkgs.age
  (pkgs.python3.withPackages (p: [
    p.pyyaml
    p.pillow
  ]))
]
