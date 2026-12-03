{
  lib,
  makeRustPlatform,
  rust-bin,
  zed-extension,
  ...
}:

let
  rust = rust-bin.stable.latest.minimal.override {
    targets = [ "wasm32-wasip2" ];
  };

  rustPlatform = makeRustPlatform {
    cargo = rust;
    rustc = rust;
  };
in
lib.extendMkDerivation {
  constructDrv = rustPlatform.buildRustPackage;

  excludeDrvArgNames = [
    "name"
    "src"
    "version"
    "extensionRoot"
    "cargoRoot"
    "grammars"
  ];

  extendDrvArgs =
    _finalAttrs:

    {
      name,
      src,
      version,
      extensionRoot ? null,
      cargoRoot ? null,
      grammars ? [ ],
      cargoBuildFlags ? [ ],
      nativeBuildInputs ? [ ],
      ...
    }:

    let
      extensionDir = if extensionRoot == null then (if cargoRoot == null then "." else cargoRoot) else extensionRoot;
      grammarArgs = lib.concatMapStringsSep " " (grammar: "${grammar}") grammars;
    in
    {
      pname = "zed-extension-${name}";
      inherit
        src
        version
        cargoRoot
        ;

      nativeBuildInputs = [
        zed-extension
      ]
      ++ nativeBuildInputs;

      buildPhase = ''
        runHook preBuild

        pushd ${extensionDir}
        cargo build --release --target wasm32-wasip2 --target-dir target ${lib.concatStringsSep " " cargoBuildFlags}
        mv target/wasm32-wasip2/release/*.wasm extension.wasm
        zed-extension populate
        popd

        runHook postBuild
      '';

      doCheck = false;

      installPhase = ''
        runHook preInstall

        pushd ${extensionDir}
        zed-extension install $out ${grammarArgs}
        popd

        runHook postInstall
      '';
    };
}
