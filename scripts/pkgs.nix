# Resolve the pinned tools without importing the working tree into the store.
let
  lock = builtins.fromJSON (builtins.readFile ../nix/flake.lock);
  source = builtins.fetchTree lock.nodes.${lock.nodes.root.inputs.nixpkgs}.locked;
in
import source {
  config = { };
  overlays = [ ];
}
