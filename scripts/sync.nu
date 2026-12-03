#!/usr/bin/env nix
#!nix develop ..#ci-sync --command nu

# Sync the latest generated extensions.
def main []: nothing -> nothing {
    $env.GIT_TERMINAL_PROMPT = "0"
    mkdir generated/extensions generated/grammars

    print "Loading existing extensions"
    let existing = glob generated/extensions/*.json | each { open }

    print "Cloning extensions registry"
    let tmp = mktemp --directory
    let registry = (
        try {
            git clone --depth 1 --quiet https://github.com/zed-industries/extensions $tmp
            load-registry $tmp
        } finally {
            rm --recursive --force $tmp
        }
    )

    let versions = (
        $existing
        | reduce --fold {} {|extension, acc| $acc | insert $extension.name $extension.version }
    )

    let pending = $registry | where ($versions | get --optional $it.name) != $it.version
    let threads = (sys cpu | length) * 2
    let results = $pending | par-each --threads $threads { sync-extension } | compact

    let updated_extensions = $results | get extension
    let updated_grammars = $results | get grammars | flatten

    let kept = $existing | where name in $registry.name and name not-in $updated_extensions.name
    let extensions = $kept | append $updated_extensions
    let grammars = $extensions | get grammars | flatten | uniq

    let stale_extensions = $existing | where name not-in $extensions.name
    for extension in $stale_extensions {
        print $"Removing stale extension: ($extension.name)"
        let json = "generated/extensions" | path join $"($extension.name).json"
        let lock = "generated/extensions" | path join $"($extension.name).lock"
        rm --force $json $lock
    }

    let stale_grammars = $existing | get grammars | flatten | uniq | where $it not-in $grammars
    for grammar in $stale_grammars {
        print $"Removing stale grammar: ($grammar)"
        let path = "generated/grammars" | path join $"($grammar).json"
        rm --force $path
    }

    print "Writing output"

    for result in $results {
        let extension = $result.extension

        let path = "generated/extensions" | path join $"($extension.name).json"
        let lock = "generated/extensions" | path join $"($extension.name).lock"

        $extension | to json --indent 2 | save --force $path
        if $result.lockfile != null {
            $result.lockfile | save --force $lock
        } else {
            rm --force $lock
        }
    }

    for grammar in $updated_grammars {
        let path = "generated/grammars" | path join $"($grammar.id).json"
        $grammar | to json --indent 2 | save --force $path
    }
}

# Load registry entries.
def load-registry [dir: path]: nothing -> table {
    cd $dir

    let entries = (
        open extensions.toml
        | items {|name, entry|
            {
                name: $name
                version: $entry.version
                submodule: $entry.submodule
                path: $entry.path?
            }
        }
    )

    let revisions = (
        git submodule status
        | lines
        | str trim
        | str trim --left --char '-'
        | parse '{rev} {submodule}'
    )

    let repositories = (
        git config --file .gitmodules --list
        | lines
        | parse 'submodule.{submodule}.url={repository}'
        | update repository { if ($in | str ends-with .git) { $in | str substring 0..<-4 } else { $in } }
    )

    $entries | join $repositories submodule | join $revisions submodule | reject submodule
}

# Sync an extension.
def sync-extension []: record -> oneof<record, nothing> {
    let extension = $in
    print --stderr $"Syncing extension: ($extension.name)"

    try {
        let source = prefetch-git $extension.repository $extension.rev
        let repo_dir = $source.path

        let extension_dir = if $extension.path != null {
            $repo_dir | path join $extension.path
        } else {
            $repo_dir
        }

        let manifest_path = $extension_dir | path join extension.toml
        if not ($manifest_path | path exists) {
            print --stderr $"Missing extension.toml for ($extension.name)"
            return null
        }

        let manifest = open $manifest_path
        let grammars = (
            $manifest.grammars?
            | default {}
            | transpose name entry
            | each { sync-grammar $extension.name }
            | sort-by id
        )

        let record = {
            name: $extension.name
            version: $manifest.version
            src: $source
            extensionRoot: $extension.path
            grammars: ($grammars | get id)
            kind: plain
        }

        let cargo_toml = $extension_dir | path join Cargo.toml
        if ($cargo_toml | path exists) {
            let rust = sync-rust-extension $extension $repo_dir
            let merged = $record | merge $rust.fields
            {extension: $merged, grammars: $grammars, lockfile: $rust.lockfile}
        } else {
            {extension: $record, grammars: $grammars, lockfile: null}
        }
    } catch {|error|
        print --stderr $"Error processing ($extension.name): ($error.msg)"
        null
    }
}

# Sync a grammar.
def sync-grammar [extension: string]: record -> record {
    let grammar = $in

    let entry = $grammar.entry
    let id = $"($extension)_($grammar.name)"

    let rev = $entry.rev? | default $entry.commit?
    let source = prefetch-git $entry.repository $rev

    let root = if ($entry.path? != null) and ($entry.path | str starts-with ./) {
        $entry.path | str substring 2..
    } else {
        $entry.path?
    }

    {
        id: $id
        name: $grammar.name
        version: $rev
        src: $source
        grammarRoot: $root
    }
}

# Sync a Rust extension.
def sync-rust-extension [extension: record, repo_dir: path]: nothing -> record {
    let repo_dir = $repo_dir | path expand
    let workspace = find-cargo-workspace $extension $repo_dir

    let tmp = mktemp --directory
    try {
        let has_lockfile = $workspace.lockfile | path exists
        let lockfile = if $has_lockfile {
            $workspace.lockfile
        } else {
            print --stderr $"Generating Cargo.lock for ($extension.name)"

            let copy_dir = $tmp | path join repo
            cp --recursive $repo_dir $copy_dir
            chmod --recursive u+w $copy_dir

            let work_dir = if $extension.path != null {
                $copy_dir | path join $extension.path
            } else {
                $copy_dir
            }

            do {
                cd $work_dir
                cargo generate-lockfile --quiet
            }

            let relative = $workspace.lockfile | path relative-to $repo_dir
            $copy_dir | path join $relative
        }

        let vendor_dir = $tmp | path join vendor

        fetch-cargo-vendor-util create-vendor-staging $lockfile $vendor_dir
        let cargo_hash = nix-hash --type sha256 --sri $vendor_dir | str trim

        let extension_root = if $workspace.root == $extension.path {
            null
        } else {
            $extension.path
        }

        let fields = {
            extensionRoot: $extension_root
            kind: rust
            cargoRoot: $workspace.root
            cargoHash: $cargo_hash
        }

        if not $has_lockfile {
            let output_hashes = calculate-cargo-output-hashes $lockfile
            let lock = {
                lockFile: $"/generated/extensions/($extension.name).lock"
                outputHashes: $output_hashes
            }

            {
                fields: ($fields | insert cargoLock $lock)
                lockfile: (open --raw $lockfile)
            }
        } else {
            {fields: $fields, lockfile: null}
        }
    } finally {
        rm --recursive --force $tmp
    }
}

# Find Cargo workspace.
def find-cargo-workspace [extension: record, repo_dir: path]: nothing -> record {
    let dir = if $extension.path != null {
        $repo_dir | path join $extension.path
    } else {
        $repo_dir
    }

    let lockfile = $dir | path join Cargo.lock
    let default = {lockfile: $lockfile, root: $extension.path}

    if $extension.path == null {
        return $default
    }

    cd $dir

    let workspace_root = try {
        cargo metadata --format-version=1 --no-deps --quiet | from json | get --optional workspace_root
    } catch {
        null
    }

    if $workspace_root == null {
        return $default
    }

    let workspace_root = $workspace_root | path expand
    let dir = $dir | path expand

    if $workspace_root != $dir {
        let relative = $workspace_root | path relative-to $repo_dir
        let root = if ($relative | is-empty) {
            null
        } else {
            $relative
        }

        let lockfile = $workspace_root | path join Cargo.lock
        return {lockfile: $lockfile, root: $root}
    }

    $default
}

# Calculate Cargo output hashes.
def calculate-cargo-output-hashes [lockfile: path]: nothing -> record {
    let lock = open --raw $lockfile | from toml

    let packages = $lock.package? | default []
    let git_packages = $packages | where source? != null and ($it.source | str starts-with git+)

    $git_packages
    | each { fetch-git-dependency }
    | compact
    | sort-by key
    | reduce --fold {} {|row, acc| $acc | insert $row.key $row.hash }
}

# Fetch a git dependency.
def fetch-git-dependency []: record -> oneof<record, nothing> {
    let package = $in
    let parsed = $package.source | str replace git+ "" | url parse

    let rev = $parsed.fragment
    if ($rev | is-empty) {
        print --stderr $"Warning: git dependency missing precise revision: ($package.name) ($package.source)"
        return null
    }

    let url = $parsed | reject params | update query "" | update fragment "" | url join
    let source = prefetch-git $url $rev --fetch-submodules

    {
        key: $"($package.name)-($package.version)"
        hash: $source.hash
    }
}

# Prefetch a git repository.
def prefetch-git [repository: string, rev: string, --fetch-submodules]: nothing -> record {
    let rev = if $rev =~ '^([0-9a-fA-F]{40}|refs/)' {
        $rev
    } else {
        $"refs/heads/($rev)"
    }

    let flags = if $fetch_submodules {
        [--fetch-submodules]
    } else {
        []
    }

    nix-prefetch-git --url $repository --rev $rev ...$flags --quiet
    | from json
    | select url rev date path sha256 hash fetchLFS fetchSubmodules deepClone leaveDotGit
}
