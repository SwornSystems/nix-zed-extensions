{
  lib,
  stdenvNoCC,
  zed-extension,
  ...
}:

lib.extendMkDerivation {
  constructDrv = stdenvNoCC.mkDerivation;

  excludeDrvArgNames = [
    "name"
    "src"
    "version"
    "extensionRoot"
    "grammars"
  ];

  extendDrvArgs =
    _finalAttrs:

    {
      name,
      src,
      version,
      extensionRoot ? null,
      grammars ? [ ],
      ...
    }:

    let
      extensionDir = if extensionRoot != null then extensionRoot else ".";
      grammarArgs = lib.concatMapStringsSep " " (grammar: "${grammar}") grammars;
    in
    {
      pname = "zed-extension-${name}";
      inherit src version;

      nativeBuildInputs = [
        zed-extension
      ];

      buildPhase = ''
        runHook preBuild

        pushd ${extensionDir}
        zed-extension populate
        popd

        runHook postBuild
      '';

      installPhase = ''
        runHook preInstall

        pushd ${extensionDir}
        zed-extension install $out ${grammarArgs}
        popd

        runHook postInstall
      '';
    };
}
