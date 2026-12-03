#!/usr/bin/env nu

# Zed extension builder.
def main []: nothing -> nothing {
    help main
}

# Populate manifest fields.
def "main populate" []: nothing -> nothing {
    mut manifest = open extension.toml

    if ("Cargo.toml" | path exists) {
        $manifest = ($manifest | upsert lib.kind Rust)
    }

    if ("extension.wasm" | path exists) {
        let version = zed-api-version extension.wasm
        $manifest = ($manifest | upsert lib.version $version)
    }

    let languages = glob languages/*/config.toml | path dirname | path relative-to $env.PWD | sort
    let languages = $manifest.languages? | default [] | append $languages | uniq
    $manifest = ($manifest | upsert languages $languages)

    let themes = glob themes/*.json | path relative-to $env.PWD | sort
    let themes = $manifest.themes? | default [] | append $themes | uniq
    $manifest = ($manifest | upsert themes $themes)

    let icon_themes = glob icon_themes/*.json | path relative-to $env.PWD | sort
    let icon_themes = $manifest.icon_themes? | default [] | append $icon_themes | uniq
    $manifest = ($manifest | upsert icon_themes $icon_themes)

    let snippets_unset = $manifest.snippets? == null
    let has_snippets_file = "snippets.json" | path exists

    if $snippets_unset and $has_snippets_file {
        $manifest = ($manifest | upsert snippets snippets.json)
    }

    $manifest | to toml | save --force extension.toml
}

# Install an extension and its grammars.
def "main install" [
    out: path # Output path.
    ...grammars: path # Grammar paths.
]: nothing -> nothing {
    let manifest = open extension.toml

    let extension_dir = $out | path join share/zed/extensions $manifest.id
    mkdir $extension_dir
    cp extension.toml $extension_dir

    if $manifest.lib?.kind? != null {
        cp extension.wasm $extension_dir
    }

    if ($grammars | is-not-empty) {
        let dir = $extension_dir | path join grammars
        mkdir $dir

        for grammar in $grammars {
            let files = glob ($grammar | path join share/zed/grammars *.wasm)
            ln --symbolic ...$files $dir
        }
    }

    if ($manifest.themes? | is-not-empty) {
        let dir = $extension_dir | path join themes
        mkdir $dir
        cp ...$manifest.themes $dir
    }

    if ($manifest.icon_themes? | is-not-empty) {
        let dir = $extension_dir | path join icon_themes
        mkdir $dir
        cp ...$manifest.icon_themes $dir
        cp --recursive icons $extension_dir
    }

    if ($manifest.languages? | is-not-empty) {
        let dir = $extension_dir | path join languages
        mkdir $dir
        cp --recursive ...$manifest.languages $dir
    }

    if ($manifest.debug_adapters? | is-not-empty) {
        for adapter in ($manifest.debug_adapters | transpose name entry) {
            let schema = $adapter.entry.schema_path? | default $"debug_adapter_schemas/($adapter.name).json"
            let target = $extension_dir | path join $schema
            mkdir ($target | path dirname)
            cp $schema $target
        }
    }

    if ($manifest.snippets? | is-not-empty) {
        let snippets = [$manifest.snippets] | flatten

        for snippet in $snippets {
            let target = $extension_dir | path join $snippet
            mkdir ($target | path dirname)
            cp $snippet $target
        }
    }
}

# Extract the Zed API version.
def zed-api-version [wasm: path]: nothing -> string {
    let section = (
        wasm-tools objdump $wasm
        | lines
        | where $it =~ 'custom "zed:api-version"'
        | parse '{name}|{start} - {end}|{rest}'
        | get --optional 0
    )

    if $section == null {
        print --stderr $"($wasm) has no zed:api-version custom section"
        exit 1
    }

    let start = $section.start | str trim | into int
    let end = $section.end | str trim | into int

    if ($end - $start) != 6 {
        print --stderr $"($wasm) has invalid zed:api-version custom section"
        exit 1
    }

    let data = open --raw $wasm | bytes at $start..<$end

    let major = $data | bytes at 0..<2 | into int --endian big
    let minor = $data | bytes at 2..<4 | into int --endian big
    let patch = $data | bytes at 4..<6 | into int --endian big

    $"($major).($minor).($patch)"
}
