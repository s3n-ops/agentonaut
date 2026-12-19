use std/log
const PROFILE_MODULE_VERSION = "0.3.9"

# Profile management for nested TOML structures
#
# Config format:
#   [profile.agent.claude]
#   description = "Claude AI agent"
#
#   [profile.container.antigravity]
#   description = "Antigravity container"

# Get profile by type and name from nested tables structure
# Examples:
#   $env.myapp.cfg.profile | get-nested "btrfs" "home"
export def "get-nested" [
    profile_type: string
    profile_name: string
]: record -> record {
    let profiles = $in
    let type_profiles = ($profiles | get --optional $profile_type)

    if ($type_profiles | is-empty) {
        error make {
            msg: $"Profile type not found: ($profile_type)"
        }
    }

    let profile = ($type_profiles | get --optional $profile_name)

    if ($profile | is-empty) {
        error make {
            msg: $"Profile not found: ($profile_type).($profile_name)"
        }
    }

    $profile
    | insert id $profile_name
    | insert type $profile_type
}

# Get all profiles of a specific type as a list of records
# Examples:
#   $env.myapp.cfg.profile | list-by-type "container"
#   → [{id: "antigravity", type: "container", ...}]
export def "list-by-type" [
    profile_type: string
]: record -> list<record> {
    let profiles = $in
    let type_profiles = ($profiles | get --optional $profile_type)

    if ($type_profiles | is-empty) {
        return []
    }

    $type_profiles
    | items {|id, fields|
        $fields
        | insert id $id
        | insert type $profile_type
    }
}

# Query profiles matching field value
export def query [field: string, value: string, profiles: list]: any -> list {
    $profiles | where ($it | get $field) == $value
}

# Print available container profiles in a formatted list
# Example: $env.myapp.cfg.profile | profile print-container-profiles
export def "print-container-profiles" [
    --hint: string = "Run: agentonaut image build <profile_name>"  # Hint shown below the profile list
]: record -> nothing {
    log info "Available container profiles:"
    let all_containers = ($in | list-by-type "container")
    [
        ""
        ($all_containers | select id description | table)
        $hint
    ] | print --raw
}
