{
  description = "Datalevin - A simple, fast and versatile Datalog database";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    clj-nix.url = "github:jlesquembre/clj-nix";
    clj-nix.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = {
    self,
    nixpkgs,
    clj-nix,
  }: let
    supportedSystems = ["x86_64-linux" "aarch64-linux"];
    forAllSystems = fn:
      nixpkgs.lib.genAttrs supportedSystems (
        system:
          fn system nixpkgs.legacyPackages.${system}
      );

    # Bump version, rev, and hash together when updating
    version = "0.10.18";
  in {
    packages = forAllSystems (
      system: pkgs:
        import ./package.nix {inherit pkgs clj-nix version;}
    );

    apps = forAllSystems (system: _pkgs: {
      default = {
        type = "app";
        program = "${self.packages.${system}.dtlv}/bin/dtlv";
        meta = {
          description = "A simple, fast and versatile Datalog database";
          homepage = "https://github.com/datalevin/datalevin";
          mainProgram = "dtlv";
        };
      };
    });

    devShells = forAllSystems (system: pkgs: {
      default = pkgs.mkShell {
        buildInputs = with pkgs; [
          jdk21
          clojure
          leiningen
          graalvmPackages.graalvm-ce
        ];
        shellHook = ''
          echo "Datalevin dev shell (v${version})"
          echo "  JDK:     ${pkgs.jdk21}/bin/java --version"
          echo "  Clojure: ${pkgs.clojure}/bin/clojure --version"
        '';
      };
    });

    checks = forAllSystems (system: pkgs: let
      pkg = self.packages.${system};
    in {
      inherit (pkg) clj-bin dtlv;

      clj-bin-check =
        pkgs.runCommand "check-clj-bin" {
          nativeBuildInputs = [pkgs.jdk21];
        } ''
          CHECK_DIR=$(mktemp -d)
          ${pkgs.jdk21}/bin/java -jar \
            "${pkg.clj-bin.lib}/dtlv-${version}.jar" \
            stat -d "$CHECK_DIR"
          echo "PASS: dtlv uberjar works"
          rm -rf "$CHECK_DIR"
          touch "$out"
        '';

      uberjar-check =
        pkgs.runCommand "check-uberjar" {
          nativeBuildInputs = [pkgs.unzip];
        } ''
          DATA=$(mktemp)
          unzip -p "${pkg.uberjar}" \
            META-INF/native-image/datalevin/datalevin/reachability-metadata.json > "$DATA"
          grep -q '"unsafeAllocated": false' "$DATA" || {
            echo "FAIL: expected unsafeAllocated: false"
            exit 1
          }
          ! grep -q '"unsafeAllocated": true' "$DATA" || {
            echo "FAIL: found unsafeAllocated: true (should have been patched)"
            exit 1
          }
          rm -f "$DATA"
          touch "$out"
        '';
    });
  };
}
