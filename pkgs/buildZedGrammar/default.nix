{
  lib,
  pkgsCross,
  ...
}:

lib.extendMkDerivation {
  constructDrv = pkgsCross.wasi32.stdenv.mkDerivation;

  excludeDrvArgNames = [
    "name"
    "src"
    "version"
    "grammarRoot"
  ];

  extendDrvArgs =
    _finalAttrs:

    {
      name,
      src,
      version,
      grammarRoot ? null,
      ...
    }:

    let
      grammarDir = if grammarRoot == null then "." else grammarRoot;
      exportSymbol = "tree_sitter_${lib.replaceStrings [ "-" ] [ "_" ] name}";
    in
    {
      pname = "zed-grammar-${name}";
      inherit src version;

      buildPhase = ''
        runHook preBuild

        pushd ${grammarDir}

        SRC="src/parser.c"
        if [ -f src/scanner.c ]; then
          SRC="$SRC src/scanner.c"
        fi

        $CC \
          -fPIC \
          -shared \
          -Os \
          -fvisibility=hidden \
          -Wl,--export=${exportSymbol} \
          -Wl,--allow-undefined \
          -Wl,--no-entry \
          -nostdlib \
          -o ${name}.wasm \
          -I src \
          $SRC

        popd

        runHook postBuild
      '';

      installPhase = ''
        runHook preInstall

        mkdir -p $out/share/zed/grammars
        cp ${grammarDir}/${name}.wasm $out/share/zed/grammars/${name}.wasm

        runHook postInstall
      '';
    };
}
