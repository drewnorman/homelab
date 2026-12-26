{
  rustPlatform,
  lldap,
}:

# Build just the provisioner's private helper from the server's pinned sources.
# Keep the stock server and its CLI unchanged.
rustPlatform.buildRustPackage {
  pname = "lldap-password-helper";
  inherit (lldap) version src cargoDeps;
  patches = [ ./lldap-password-stdin.patch ];
  cargoBuildFlags = [
    "-p"
    "lldap_set_password"
  ];
  cargoTestFlags = [
    "-p"
    "lldap_set_password"
  ];
}
