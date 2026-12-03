{
  lib,
  writers,
  coreutils,
  wasm-tools,
}:

writers.writeNuBin "zed-extension" {
  makeWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [
      coreutils
      wasm-tools
    ])
  ];
} (builtins.readFile ./zed-extension.nu)
