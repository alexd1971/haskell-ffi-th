{
  description = "Template Haskell helpers for generating Haskell-to-Dart FFI exports";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];
      forAllSystems = f:
        builtins.listToAttrs
          (map
            (system: {
              name = system;
              value = f (import nixpkgs { inherit system; });
            })
            systems);
    in
    {
      packages = forAllSystems (pkgs:
        let
          haskellPackages = pkgs.haskell.packages.ghc9103;
        in
        {
          default = haskellPackages.callPackage ./nix/generated/haskell-ffi-th.nix { };
        });

      devShells = forAllSystems (pkgs:
        {
          default = pkgs.mkShell {
            packages = [
              pkgs.cabal-install
              pkgs.haskell.packages.ghc9103.ghc
            ];
          };
        });
    };
}
