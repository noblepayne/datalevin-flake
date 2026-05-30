{
  pkgs,
  clj-nix,
  version ? "0.10.18",
}: let
  inherit (pkgs) lib;

  src = pkgs.stdenv.mkDerivation {
    name = "datalevin-source-${version}";
    src = pkgs.fetchFromGitHub {
      owner = "datalevin";
      repo = "datalevin";
      rev = version;
      hash = "sha256-CyLSzs8pBkc+2idEjrC0Uv3GCn54BxLQqF4sRROL3oA=";
    };
    dontBuild = true;
    dontConfigure = true;
    installPhase = ''
      mkdir $out
      cp -rT . $out
      cp ${./deps-lock.json} $out/deps-lock.json
      sed -i 's|"src" "target/classes"|"src" "target/classes" "resources"|' $out/deps.edn
    '';
  };

  clj-bin = clj-nix.lib.mkCljApp {
    inherit pkgs;
    modules = [
      {
        projectSrc = src;
        name = "datalevin/dtlv";
        inherit version;
        main-ns = "datalevin.main";
        lockfile = ./deps-lock.json;
        java-opts = [
          "--add-opens=java.base/java.lang=ALL-UNNAMED"
          "--add-opens=java.base/java.nio=ALL-UNNAMED"
          "--add-opens=java.base/java.util=ALL-UNNAMED"
          "--add-opens=java.base/sun.nio.ch=ALL-UNNAMED"
          "--enable-native-access=ALL-UNNAMED"
          "-Dclojure.compiler.direct-linking=true"
        ];
        javacOpts = {
          src-dirs = ["src/java"];
          javac-opts = ["--release" "21"];
        };
        compileCljOpts = {
          ns-compile = ["datalevin.main"];
        };
        uberOpts = {
          exclude = [''\.clj-kondo/.*'' ''clj-kondo\.exports/.*''];
        };
      }
    ];
  };

  uberjar =
    pkgs.runCommand "dtlv-${version}-uberjar.jar" {
      nativeBuildInputs = [pkgs.unzip pkgs.zip pkgs.jq];
      jar = "${clj-bin.lib}/dtlv-${version}.jar";
    } ''
      cp "$jar" "$out"
      chmod +w "$out"
      cd $(mktemp -d)
      unzip -o "$out" \
        META-INF/native-image/datalevin/datalevin/reachability-metadata.json
      jq 'walk(if type == "object" and has("unsafeAllocated") then .unsafeAllocated = false else . end)' \
        META-INF/native-image/datalevin/datalevin/reachability-metadata.json > patched.json
      mv patched.json META-INF/native-image/datalevin/datalevin/reachability-metadata.json
      zip -f "$out" \
        META-INF/native-image/datalevin/datalevin/reachability-metadata.json
      unzip -p "$out" \
        META-INF/native-image/datalevin/datalevin/reachability-metadata.json \
        | grep -q '"unsafeAllocated": false' || {
          echo "FAIL: patching reachability-metadata failed"
          exit 1
        }
    '';

  dtlv = pkgs.buildGraalvmNativeImage {
    pname = "dtlv";
    inherit version;

    src = uberjar;

    nativeBuildInputs = [pkgs.patchelf];

    extraNativeImageBuildArgs = [
      "-H:+ReportExceptionStackTraces"
    ];

    # TODO: needed?
    dontStrip = true;

    # N.B.: libstdc++ is required by libjniDTLV.so, dtlv stat -d <tmpdir> will fail without it.
    postInstall = ''
      patchelf --add-needed libstdc++.so.6 $out/bin/dtlv
      patchelf --add-needed libgomp.so.1 $out/bin/dtlv
      patchelf --add-rpath "${pkgs.stdenv.cc.cc.lib}/lib" $out/bin/dtlv
    '';

    doInstallCheck = true;
    nativeInstallCheckInputs = [pkgs.writableTmpDirAsHomeHook];
    installCheckPhase = ''
      CHECK_DIR=$(mktemp -d)
      $out/bin/dtlv stat -d "$CHECK_DIR"
      echo "PASS: dtlv native binary works"
      rm -rf "$CHECK_DIR"
    '';

    meta = {
      description = "A simple, fast and versatile Datalog database";
      homepage = "https://github.com/datalevin/datalevin";
      license = lib.licenses.epl20;
      mainProgram = "dtlv";
      platforms = ["x86_64-linux" "aarch64-linux"];
    };
  };
in {
  inherit src clj-bin uberjar dtlv;
  default = dtlv;
}
