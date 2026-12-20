# Stateless TOML configuration discovery, loading, setup, and profile queries.

use std/log

const CFG_MODULE_VERSION = "0.9.1"

#
# Public interface
#

# Locate the active configuration file across the 4-level precedence chain.
export def locate [
    app_name: string
    --name: string = "config"
    --root-path: directory
    --config: path
]: nothing -> record<path: oneof<path, nothing>, source: oneof<string, nothing>, candidates: table<source: string, path: path, exists: bool>> {
    let resolved_root = if ($root_path != null) { $root_path } else { null }
    let resolved_config = if ($config != null) { $config } else { null }

    resolve-location {
        app_name: $app_name
        name: $name
        root_path: $resolved_root
        config: $resolved_config
    }
}

# Load TOML configuration, apply env overrides, and expand tilde paths.
export def load [
    app_name: string
    --name: string = "config"
    --root-path: directory
    --config: path
    --env-overrides: record = {}
]: nothing -> record {
    let resolved_root = if ($root_path != null) { $root_path } else { null }
    let resolved_config = if ($config != null) { $config } else { null }

    let found = (
        resolve-location {
            app_name: $app_name
            name: $name
            root_path: $resolved_root
            config: $resolved_config
        }
    )

    if ($found.path == null) {
        let checked = (
            $found.candidates
            | each {|c| $"  ($c.source): ($c.path)" }
            | str join "\n"
        )
        error make --unspanned {
            msg: $"Config file not found for app '($app_name)' \(name: '($name)'\)"
            help: $"Checked candidates:\n($checked)"
        }
    }

    let raw_cfg = (
        try {
            open $found.path
        } catch {|err|
            error make --unspanned {
                msg: $"Failed to load config ($found.path): ($err.msg)"
            }
        }
    )

    let raw_type = ($raw_cfg | describe --detailed | get type)
    if $raw_type != "record" {
        error make --unspanned {
            msg: $"Config file ($found.path) must parse to a record, got ($raw_type)"
        }
    }

    let with_root = if ($resolved_root != null) {
        let expanded_root = (
            expand-tilde-string ($resolved_root | into string)
            | path expand
        )
        $raw_cfg | upsert root_path $expanded_root
    } else {
        $raw_cfg
    }

    let result = (
        $with_root
        | apply-env-overrides $env_overrides
        | expand-tildes
    )

    log debug $"Loaded config for ($app_name) from ($found.path) \(($found.source)\)"
    $result
}

# Copy the skeleton configuration into the user XDG config directory if missing.
export def setup [
    app_name: string
    root_path: directory
    --name: string = "config"
]: nothing -> record<created: bool, path: string> {
    validate-non-empty "app_name" $app_name
    validate-non-empty "name" $name

    let target_dir = ((xdg-config-home) | path join $app_name)
    let target_path = ($target_dir | path join $"($name).toml")

    if ($target_path | path exists) {
        return {created: false, path: $target_path}
    }

    let expanded_root = (
        expand-tilde-string ($root_path | into string)
        | path expand
    )
    let skel_path = ($expanded_root | path join "conf" $"($name).skel.toml")

    if not ($skel_path | path exists) {
        error make --unspanned {
            msg: $"Skeleton config not found: ($skel_path)"
        }
    }

    if not ($target_dir | path exists) {
        try {
            mkdir $target_dir
        } catch {|err|
            error make --unspanned {
                msg: $"Failed to create config directory ($target_dir): ($err.msg)"
            }
        }
    }

    try {
        cp $skel_path $target_path
    } catch {|err|
        error make --unspanned {
            msg: $"Failed to copy skeleton config ($skel_path) to ($target_path): ($err.msg)"
        }
    }

    {created: true, path: $target_path}
}

# Retrieve one named profile from a config record with id and type injected.
export def "profile get" [
    kind: string
    id: string
]: record -> record {
    let cfg = $in
    let profiles = ($cfg | get --optional profile)

    if ($profiles == null) or (($profiles | describe --detailed | get type) != "record") {
        error make --unspanned {
            msg: $"Profile kind not found: ($kind)"
            help: "No [profile] table configured."
        }
    }

    let kind_profiles = ($profiles | get --optional $kind)
    if ($kind_profiles == null) or (($kind_profiles | describe --detailed | get type) != "record") {
        let valid_kinds = ($profiles | columns | sort)
        let help_msg = if ($valid_kinds | is-empty) {
            "No profile kinds configured."
        } else {
            $"Valid profile kinds: ($valid_kinds | str join ', ')"
        }
        error make --unspanned {
            msg: $"Profile kind not found: ($kind)"
            help: $help_msg
        }
    }

    let entry = ($kind_profiles | get --optional $id)
    if ($entry == null) or (($entry | describe --detailed | get type) != "record") {
        let valid_ids = ($kind_profiles | columns | sort)
        let help_msg = if ($valid_ids | is-empty) {
            $"No ($kind) profiles configured."
        } else {
            $"Valid ($kind) profiles: ($valid_ids | str join ', ')"
        }
        error make --unspanned {
            msg: $"Profile not found: ($kind).($id)"
            help: $help_msg
        }
    }

    $entry
    | upsert id $id
    | upsert type $kind
}

# List all profiles of a given kind as a table sorted by id.
export def "profile list" [
    kind: string
]: record -> table {
    let cfg = $in
    let profiles = ($cfg | get --optional profile)

    if ($profiles == null) {
        return []
    }

    let profiles_type = ($profiles | describe --detailed | get type)
    if $profiles_type != "record" {
        error make --unspanned {
            msg: $"Config 'profile' must be a record, got ($profiles_type)"
        }
    }

    let kind_profiles = ($profiles | get --optional $kind)
    if ($kind_profiles == null) {
        return []
    }

    let kind_type = ($kind_profiles | describe --detailed | get type)
    if $kind_type != "record" {
        error make --unspanned {
            msg: $"Profile kind '($kind)' must be a record, got ($kind_type)"
        }
    }

    if ($kind_profiles | columns | is-empty) {
        return []
    }

    $kind_profiles
    | items {|id, fields|
        let entry_type = ($fields | describe --detailed | get type)
        if $entry_type != "record" {
            error make --unspanned {
                msg: $"Profile '($kind).($id)' must be a record, got ($entry_type)"
            }
        }
        $fields
        | upsert id $id
        | upsert type $kind
    }
    | collect
    | sort-by id
}

#
# Private helpers
#

def validate-non-empty [label: string, value: string]: nothing -> nothing {
    if ($value | is-empty) {
        error make --unspanned {
            msg: $"($label) must not be empty"
        }
    }
}

# Expand leading "~" or "~/" against $env.HOME without touching relative or ~user paths.
def expand-tilde-string [val: string]: nothing -> string {
    if $val == "~" {
        $env.HOME | path expand --no-symlink
    } else if ($val | str starts-with "~/") {
        $env.HOME
        | path join ($val | str substring 2..)
        | path expand --no-symlink
    } else {
        $val
    }
}

def xdg-config-home []: nothing -> path {
    let xdg = ($env.XDG_CONFIG_HOME? | default "")
    if ($xdg | is-not-empty) {
        expand-tilde-string $xdg | path expand
    } else {
        $env.HOME | path join ".config" | path expand --no-symlink
    }
}

def resolve-location [
    opts: record
]: nothing -> record<path: oneof<path, nothing>, source: oneof<string, nothing>, candidates: table<source: string, path: path, exists: bool>> {
    validate-non-empty "app_name" $opts.app_name
    validate-non-empty "name" $opts.name

    if ($opts.config != null) {
        let expanded = (
            expand-tilde-string ($opts.config | into string)
            | path expand
        )
        let exists = ($expanded | path exists)
        let candidate = {source: "explicit", path: $expanded, exists: $exists}
        return {
            path: (if $exists { $expanded } else { null })
            source: (if $exists { "explicit" } else { null })
            candidates: [$candidate]
        }
    }

    let xdg_home = (xdg-config-home)
    let raw_candidates = if ($opts.root_path != null) {
        let expanded_root = (
            expand-tilde-string ($opts.root_path | into string)
            | path expand
        )
        [
            {
                source: "project"
                path: ($expanded_root | path join "conf" $"($opts.name).toml")
            }
            {
                source: "user"
                path: ($xdg_home | path join $opts.app_name $"($opts.name).toml")
            }
            {
                source: "system"
                path: $"/etc/($opts.app_name)/($opts.name).toml"
            }
            {
                source: "skeleton"
                path: ($expanded_root | path join "conf" $"($opts.name).skel.toml")
            }
        ]
    } else {
        [
            {
                source: "user"
                path: ($xdg_home | path join $opts.app_name $"($opts.name).toml")
            }
            {
                source: "system"
                path: $"/etc/($opts.app_name)/($opts.name).toml"
            }
        ]
    }

    let candidates = (
        $raw_candidates
        | each {|c| {source: $c.source, path: $c.path, exists: ($c.path | path exists)} }
    )
    let matches = ($candidates | where exists)

    if ($matches | is-empty) {
        {path: null, source: null, candidates: $candidates}
    } else {
        let hit = ($matches | first)
        {path: $hit.path, source: $hit.source, candidates: $candidates}
    }
}

def apply-env-overrides [overrides: record]: record -> record {
    let config = $in
    if ($overrides | columns | is-empty) {
        return $config
    }

    $overrides
    | items {|env_var, dot_path| {env_var: $env_var, dot_path: $dot_path} }
    | reduce --fold $config {|entry, acc|
        let env_val = ($env | get --optional $entry.env_var)
        if ($env_val | is-not-empty) {
            let cell_path = ($entry.dot_path | split row "." | into cell-path)
            $acc | upsert $cell_path $env_val
        } else {
            $acc
        }
    }
}

def expand-tildes []: oneof<record, list, table, string, int, float, bool, datetime, filesize, duration, nothing> -> oneof<record, list, table, string, int, float, bool, datetime, filesize, duration, nothing> {
    let val = $in
    let val_type = ($val | describe --detailed | get type)

    match $val_type {
        "record" => {
            $val
            | items {|key, value| {key: $key, value: ($value | expand-tildes)} }
            | reduce --fold {} {|entry, acc| $acc | insert $entry.key $entry.value }
        }
        "list" | "table" => {
            $val | each {|item| $item | expand-tildes }
        }
        "string" => {
            expand-tilde-string $val
        }
        _ => $val
    }
}
