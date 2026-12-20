# Flat module by design: Nushell 0.114+ requires both `export module` and
# `export use` for submodules or calls fall through to the external podman binary.
use std/log

const PODMAN_MODULE_VERSION = "0.7.13"

#
# Top-level commands
#

# Return the installed Podman version string without the "podman version " prefix
export def version []: nothing -> string {
    let raw = (run-podman ["--version"] "Failed to get Podman version")
    $raw | str trim | str replace "podman version " ""
}

# Run a Kubernetes pod YAML manifest via podman kube play
export def "kube play" [
    yaml_path: string       # Path to Kubernetes pod YAML file
    --network: string = ""  # Container Network name (omitted when empty)
    --replace               # Replace an existing pod with the same name
]: nothing -> nothing {
    let replace_flags = if $replace { ["--replace"] } else { [] }
    let network_flags = if ($network | is-not-empty) {
        ["--network" $network]
    } else {
        []
    }
    let cmd_args = (
        ["kube" "play"]
        | append $replace_flags
        | append $network_flags
        | append [$yaml_path]
    )

    run-podman $cmd_args $"Failed to run podman kube play for ($yaml_path)" | ignore
}

# Execute a command inside a running container
export def exec [
    container: string       # Target container name or ID
    --workdir: string = ""  # Working directory inside the container
    --stream                # Stream stdout/stderr directly to terminal (mutually exclusive with --interactive)
    --interactive           # Allocate PTY (--tty --interactive) attached to terminal
    ...args: string         # Command and arguments executed inside the container
]: nothing -> oneof<string, nothing> {
    if $stream and $interactive {
        error make {msg: "--stream and --interactive are mutually exclusive"}
    }

    if ($args | is-empty) {
        error make {msg: $"No command specified for podman exec on container ($container)"}
    }

    let mode_flags = if $interactive {
        ["--tty" "--interactive"]
    } else {
        []
    }
    let workdir_flags = if ($workdir | is-not-empty) {
        ["--workdir" $workdir]
    } else {
        []
    }
    let cmd_args = (
        ["exec"]
        | append $mode_flags
        | append $workdir_flags
        | append [$container]
        | append $args
    )
    let context = $"Failed to exec in container ($container)"

    if $stream or $interactive {
        run-podman-passthrough $cmd_args $context
        null
    } else {
        run-podman $cmd_args $context
    }
}

#
# Container commands
#

# List running containers as a structured table
export def "container ps" []: nothing -> table<id: string, name: string, image: string, state: string, status: string, pod: string> {
    let raw = (run-podman ["ps" "--format" "json"] "Failed to list containers")
    if ($raw | str trim | is-empty) {
        return []
    }

    let rows = (
        try {
            $raw | from json | default []
        } catch {|err|
            error make {msg: $"Failed to parse container list: ($err.msg)"}
        }
    )

    $rows | each {|row|
        {
            id: ($row.Id | str substring 0..<12)
            name: ($row.Names? | default [] | str join ", ")
            image: ($row.Image? | default "")
            state: ($row.State? | default "")
            status: ($row.Status? | default "")
            pod: ($row.PodName? | default "")
        }
    }
}

# Stop a running container by name or ID
export def "container stop" [
    name: string  # Container name or ID
]: nothing -> nothing {
    run-podman ["stop" $name] $"Failed to stop container ($name)" | ignore
}

# Restart a container by name or ID
export def "container restart" [
    name: string  # Container name or ID
]: nothing -> nothing {
    run-podman ["restart" $name] $"Failed to restart container ($name)" | ignore
}

#
# Pod commands
#

# Check if a pod exists by name
export def "pod exists" [
    pod_name: string  # Pod name
]: nothing -> bool {
    run-podman-exists ["pod" "exists" $pod_name] $"Failed to check pod ($pod_name)"
}

# Inspect a pod and return its current state string (e.g. "Running")
export def "pod state" [
    pod_name: string  # Pod name
]: nothing -> string {
    let raw = (
        run-podman
            ["pod" "inspect" $pod_name "--format" "{{.State}}"]
            $"Failed to inspect pod ($pod_name)"
    )
    $raw | str trim
}

# Start an existing pod
export def "pod start" [
    pod_name: string  # Pod name
]: nothing -> nothing {
    run-podman ["pod" "start" $pod_name] $"Failed to start pod ($pod_name)" | ignore
}

# Stop a running pod
export def "pod stop" [
    pod_name: string  # Pod name
]: nothing -> nothing {
    run-podman ["pod" "stop" $pod_name] $"Failed to stop pod ($pod_name)" | ignore
}

# Remove a pod and all its containers
export def "pod rm" [
    pod_name: string  # Pod name
]: nothing -> nothing {
    run-podman ["pod" "rm" $pod_name] $"Failed to remove pod ($pod_name)" | ignore
}

# List pods as a structured table, optionally filtered by name prefix
export def "pod ps" [
    --prefix: string = ""  # Optional pod name prefix (filters by name=<prefix>-)
]: nothing -> table<id: string, name: string, status: string, created: datetime, containers: int> {
    let filter_flags = if ($prefix | is-not-empty) {
        ["--filter" $"name=($prefix)-"]
    } else {
        []
    }
    let cmd_args = (["pod" "ls" "--format" "json"] | append $filter_flags)
    let raw = (run-podman $cmd_args "Failed to list pods")

    if ($raw | str trim | is-empty) {
        return []
    }

    let rows = (
        try {
            $raw | from json | default []
        } catch {|err|
            error make {msg: $"Failed to parse pod list: ($err.msg)"}
        }
    )

    try {
        $rows | each {|row|
            {
                id: ($row.Id | str substring 0..<12)
                name: $row.Name
                status: $row.Status
                created: ($row.Created | into datetime)
                containers: ($row.Containers? | default [] | length)
            }
        }
    } catch {|err|
        error make {msg: $"Failed to parse pod list fields: ($err.msg)"}
    }
}

#
# Network commands
#

# Check if a Container Network exists
export def "network exists" [
    network_name: string  # Network name
]: nothing -> bool {
    run-podman-exists ["network" "exists" $network_name] $"Failed to check network ($network_name)"
}

# Create a bridge Container Network
export def "network create" [
    network_name: string  # Network name
]: nothing -> nothing {
    (
        run-podman
            ["network" "create" "--driver" "bridge" $network_name]
            $"Failed to create network ($network_name)"
        | ignore
    )
}

# Remove a Container Network, returning true when removed or false if missing with --ignore-missing
export def "network remove" [
    network_name: string  # Network name
    --ignore-missing      # Return false instead of throwing when network does not exist
]: nothing -> bool {
    (
        run-podman-remove
            ["network" "rm" $network_name]
            $"Failed to remove network ($network_name)"
            ["not found" "no such network"]
            --ignore-missing=$ignore_missing
    )
}

# Ensure a Container Network exists, creating it if missing
export def "network ensure" [
    network_name: string  # Network name
]: nothing -> nothing {
    if not (network exists $network_name) {
        network create $network_name
    }
}

#
# Image commands
#

# Build a container image from a Containerfile using an isolated temporary directory
export def "image build" [
    image_tag: string                   # Image tag to assign (e.g. localhost/claude:latest)
    containerfile: string               # Path to the Containerfile
    context: string                     # Build context directory
    --base-image-override: string = ""  # Replace the first FROM image in the Containerfile
    --build-args: record = {}           # Build arguments passed as --build-arg key=value
    --no-cache                          # Disable build cache
]: nothing -> nothing {
    let containerfile_abs = ($containerfile | path expand)
    let context_abs = ($context | path expand)

    if not ($containerfile_abs | path exists) {
        error make {msg: $"Containerfile not found: ($containerfile_abs)"}
    }

    if not ($context_abs | path exists) {
        error make {msg: $"Context not found: ($context_abs)"}
    }

    let override_content = if ($base_image_override | is-not-empty) {
        let content = (
            try {
                open --raw $containerfile_abs | into string
            } catch {|err|
                error make {msg: $"Failed to read Containerfile ($containerfile_abs): ($err.msg)"}
            }
        )
        let modified = (
            $content
            | str replace --regex --no-expand '(?m)^FROM\s+\S+' $"FROM ($base_image_override)"
        )
        if $modified == $content {
            error make {msg: $"No FROM instruction found in ($containerfile_abs)"}
        }
        $modified
    } else {
        null
    }

    let build_arg_list = (
        $build_args
        | items {|key, value| ["--build-arg" $"($key)=($value)"] }
        | flatten
    )
    let no_cache_flag = if $no_cache { ["--no-cache"] } else { [] }

    with-temp-dir {|temp_dir|
        let build_containerfile = if ($override_content != null) {
            let sanitized_tag = ($image_tag | str replace --all --regex "/|:" "_")
            let temp_file = ($temp_dir | path join $"Containerfile.($sanitized_tag)")
            try {
                $override_content | save --force $temp_file
            } catch {|err|
                error make {msg: $"Failed to write temporary Containerfile: ($err.msg)"}
            }
            $temp_file
        } else {
            $containerfile_abs
        }

        let empty_auth = ($temp_dir | path join "podman-empty-auth.json")
        try {
            {auths: {}} | to json | save --force $empty_auth
        } catch {|err|
            error make {msg: $"Failed to write empty authfile: ($err.msg)"}
        }

        # --pull=newer refreshes floating base image tags (e.g. debian:trixie-slim).
        # Local-only base images (localhost/...) are used as they are.
        let cmd_args = (
            [
                "build"
                "--authfile" $empty_auth
                "--pull=newer"
                "--security-opt" "seccomp=unconfined"
                "-t" $image_tag
                "-f" $build_containerfile
            ]
            | append $build_arg_list
            | append $no_cache_flag
            | append [$context_abs]
        )

        run-podman $cmd_args $"Build failed for ($image_tag)" | ignore
    }
}

# List local container images as a structured table
export def "image list" []: nothing -> table<repo: string, tag: string, image_tag: string, id: string, size: filesize, created: string, dangling: bool> {
    let format_str = "{{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.Size}}\t{{.CreatedSince}}\t{{.Dangling}}"
    let raw = (run-podman ["images" "--format" $format_str] "Failed to list images")

    if ($raw | str trim | is-empty) {
        return []
    }

    try {
        $raw
        | from tsv --noheaders
        | rename repo tag id size created dangling
        | insert image_tag {|r| $"($r.repo):($r.tag)" }
        | update size {|r| $r.size | into filesize }
        | update dangling {|r| $r.dangling == "true" }
        | select repo tag image_tag id size created dangling
    } catch {|err|
        error make {msg: $"Failed to parse image list: ($err.msg)"}
    }
}

# Remove an image by tag or ID, returning true when removed or false if missing with --ignore-missing
export def "image remove" [
    image_ref: string  # Image tag or ID
    --force            # Force removal even when referenced by stopped containers
    --ignore-missing   # Return false instead of throwing when image does not exist
]: nothing -> bool {
    let force_flags = if $force { ["--force"] } else { [] }
    let cmd_args = (["rmi"] | append $force_flags | append [$image_ref])

    (
        run-podman-remove
            $cmd_args
            $"Failed to remove image ($image_ref)"
            ["image not known" "no such image"]
            --ignore-missing=$ignore_missing
    )
}

#
# Private helpers
#

def run-podman [
    args: list<string>
    context: string
]: nothing -> string {
    log debug $"podman ($args | str join ' ')"
    let result = (^podman ...$args | complete)

    if $result.exit_code != 0 {
        error make {msg: $"($context): ($result.stderr | str trim)"}
    }

    $result.stdout
}

def run-podman-exists [
    args: list<string>
    context: string
]: nothing -> bool {
    log debug $"podman ($args | str join ' ')"
    let result = (^podman ...$args | complete)

    match $result.exit_code {
        0 => true
        1 => false
        _ => {
            error make {msg: $"($context): ($result.stderr | str trim)"}
        }
    }
}

def run-podman-remove [
    args: list<string>
    context: string
    missing_patterns: list<string>
    --ignore-missing
]: nothing -> bool {
    log debug $"podman ($args | str join ' ')"
    let result = (^podman ...$args | complete)

    if $result.exit_code == 0 {
        true
    } else {
        let stderr = ($result.stderr | str trim)
        let stderr_lower = ($stderr | str lowercase)
        let is_missing = ($missing_patterns | any {|p| $stderr_lower | str contains $p })

        if $ignore_missing and $is_missing {
            false
        } else {
            error make {msg: $"($context): ($stderr)"}
        }
    }
}

def run-podman-passthrough [
    args: list<string>
    context: string
]: nothing -> nothing {
    log debug $"podman ($args | str join ' ')"
    try {
        ^podman ...$args
    } catch {|err|
        error make {msg: $"($context): ($err.msg)"}
    }
}

# Avoid `try ... finally` because nu-lint embeds an older Nushell parser
def with-temp-dir [action: closure]: nothing -> nothing {
    let tmp = (
        try {
            mktemp --directory
        } catch {|err|
            error make {msg: $"Failed to create temporary directory: ($err.msg)"}
        }
    )

    let outcome = (
        try {
            do $action $tmp
            {ok: true, msg: ""}
        } catch {|err|
            {ok: false, msg: $err.msg}
        }
    )

    try {
        rm --recursive --force $tmp
    } catch {|err|
        log debug $"Failed to remove temporary directory ($tmp): ($err.msg)"
    }

    if not $outcome.ok {
        error make {msg: $outcome.msg}
    }
}
