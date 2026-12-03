#!/usr/bin/env nix
#!nix develop ..#ci-test --command nu

use std/assert

# Build test extensions.
def main [
    nixpkgs: string = "github:NixOS/nixpkgs/nixos-26.11", # nixpkgs version to use.
]: nothing -> nothing {
    let extensions = [
        [name, files, directories];
        [catppuccin, [extension.toml], [themes]]
        [nix, [extension.toml extension.wasm], [grammars languages]]
        [aura-theme, [extension.toml], [themes]]
        [metal, [extension.toml extension.wasm], [grammars languages]]
        [deputy, [extension.toml extension.wasm], []]
    ]

    let installables = $extensions.name | each {|name| $".#zed-extensions.($name)" }
    let outputs = (
        nix build ...$installables --json --override-input nixpkgs $nixpkgs
        | from json
        | get outputs.out
        | wrap out
    )

    for extension in ($extensions | merge $outputs) {
        let root: string = $"($extension.out)/share/zed/extensions/($extension.name)"
        tree $root

        for file in $extension.files {
            assert equal ($"($root)/($file)" | path expand | path type) file
        }

        for directory in $extension.directories {
            assert equal ($"($root)/($directory)" | path expand | path type) dir
        }
    }
}
