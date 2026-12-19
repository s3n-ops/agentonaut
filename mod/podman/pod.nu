use std/log

# Check if a pod exists by name
export def exists [
    pod_name: string  # Pod name
]: any -> bool {
    let result = (^podman pod ls --format json | complete)
    if $result.exit_code != 0 {
        error make {msg: $"Failed to list pods: ($result.stderr | str trim)"}
    }
    (
        $result.stdout
        | from json
        | where Name == $pod_name
        | length
    ) > 0
}

# Stop a running pod
export def stop [
    pod_name: string  # Pod name
]: any -> nothing {
    log info $"Stopping pod: ($pod_name)"

    let result = (^podman pod stop $pod_name | complete)

    if $result.exit_code == 0 {
        log info $"Pod stopped: ($pod_name)"
    } else {
        error make {msg: $"Failed to stop pod ($pod_name): ($result.stderr | str trim)"}
    }
}

# Remove a pod and all its containers
export def rm [
    pod_name: string  # Pod name
]: any -> nothing {
    log info $"Removing pod: ($pod_name)"

    let result = (^podman pod rm $pod_name | complete)

    if $result.exit_code == 0 {
        log info $"Pod removed: ($pod_name)"
    } else {
        error make {msg: $"Failed to remove pod ($pod_name): ($result.stderr | str trim)"}
    }
}

# List agentonaut pods, both agent pods and the shared MCP pod
export def ps [
    prefix: string = "agentonaut"  # Pod name prefix to filter by
]: any -> string {
    let result = (^podman pod ls --filter $"name=($prefix)-" | complete)

    if $result.exit_code != 0 {
        error make {msg: $"Failed to list pods: ($result.stderr | str trim)"}
    }

    $result.stdout
}

