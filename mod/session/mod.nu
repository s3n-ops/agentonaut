use std/log

use podman
use profile

const SESSION_MODULE_VERSION = "0.1.1"

#
# Public interface
#

# Start a Session for an Agent against a Workspace and tear down the Agent Pod on exit
export def launch [
    workspace_path: string          # Host directory mounted as primary Workspace
    --name: string = ""             # Container name override (default: container profile or container id)
    --agent: string = ""            # Agent id (default: cfg.agentonaut.default_agent)
    --profile: string = ""          # Kube Profile id (default: cfg.kube.default_profile)
    --add-workspace: any = []       # Additional Workspaces: list<string>, string, or NUON list string
    --dangerously-skip-permissions  # Forward AGENT_SKIP_PERMISSIONS="true"
    --model: string = ""            # Forward AGENT_MODEL
    --prompt: string = ""           # Forward AGENT_PROMPT
]: record -> nothing {
    let cfg = $in

    # Validate all inputs before any Podman call or filesystem write
    let parsed_add_workspace = (parse-add-workspace $add_workspace)
    let resolved_agent = if ($agent | is-empty) {
        $cfg.agentonaut.default_agent
    } else {
        $agent
    }

    validate-agent $cfg.profile $resolved_agent
    log info $"Using agent: ($resolved_agent)"

    let agent_profile = ($cfg.profile | profile get-nested "agent" $resolved_agent)
    let container_profile = ($cfg.profile | profile get-nested "container" $agent_profile.container)
    let container_name = if ($name | is-empty) {
        $container_profile | get --optional container_name | default $agent_profile.container
    } else {
        $name
    }

    let workspace_expanded = ($workspace_path | path expand)
    if not ($workspace_expanded | path exists) {
        error make {msg: $"Workspace path does not exist: ($workspace_path)"}
    }

    let additional_workspaces = (resolve-additional-workspaces $parsed_add_workspace)

    let profile_id = if ($profile | is-empty) {
        $cfg.kube.default_profile
    } else {
        $profile
    }

    log info $"Using kube profile: ($profile_id)"
    let kube_profile = ($cfg.profile | profile get-nested "kube" $profile_id)
    let mcps_data = (resolve-mcps-data $cfg.profile $kube_profile.mcp_profiles)

    let template_data = (
        build-template-data
            $cfg
            $agent_profile
            $container_profile
            $container_name
            $workspace_expanded
            $additional_workspaces
            $mcps_data
            $dangerously_skip_permissions
            $model
            $prompt
    )

    podman network ensure $cfg.agentonaut.podman.network

    if ($template_data.shared_mcps | is-not-empty) {
        ensure-shared-pod $cfg $template_data
    }

    log info "Rendering pod YAML..."
    let master_template_path = ($cfg.root_path | path join $cfg.kube.template_dir "pod.yaml.j2")
    let tmp_file_path = ($cfg.kube.tmp_dir | path join $"kube-($template_data.agent_name).yaml")
    render-kube-template $master_template_path $template_data $tmp_file_path

    log info $"Starting pod ($template_data.pod_name) with podman kube play..."
    log warning "First start may take several minutes (--userns=keep-id ownership mapping)."
    let play_result = (
        podman-kube-play
            $cfg.agentonaut.podman.network
            $tmp_file_path
            --replace
    )

    if $play_result.exit_code != 0 {
        log error $"Failed to start pod: ($play_result.stderr | str trim)"
        error make {msg: "Failed to start pod with podman kube play"}
    }

    log info "Pod started, setting up MCPs..."
    let full_container_name = $"($template_data.pod_name)-($template_data.container_name)"

    let session_err = (
        try {
            register-mcps $template_data $full_container_name
            log info "Attaching to container..."
            podman-attach $full_container_name
            null
        } catch {|err|
            $err
        }
    )

    # Tear down only this Agent Pod; other Agent Pods and the Shared MCP Pod keep running
    log info "Cleaning up pod..."
    try {
        podman pod stop $template_data.pod_name
    } catch {|err|
        log warning $"Could not stop pod ($template_data.pod_name): ($err.msg)"
    }

    try {
        podman pod rm $template_data.pod_name
        log info $"Pod removed: ($template_data.pod_name)"
    } catch {|err|
        log warning $"Could not remove pod ($template_data.pod_name): ($err.msg)"
    }

    if ($session_err != null) {
        error make {msg: $session_err.msg}
    }
}

# Stop and remove either an Agent Pod or the Shared MCP Pod
export def abort [
    --agent: string = ""            # Agent id whose Agent Pod to remove (default: cfg.agentonaut.default_agent)
    --shared                        # Remove the Shared MCP Pod instead of an Agent Pod
]: record -> nothing {
    let cfg = $in

    if $shared and ($agent | is-not-empty) {
        error make {
            msg: "--shared and --agent are mutually exclusive"
            help: "The shared MCP pod is not tied to an agent. Use either --shared or --agent."
        }
    }

    let pod_name = if $shared {
        $cfg.agentonaut.podman.shared_pod_name
    } else {
        let resolved_agent = if ($agent | is-empty) {
            $cfg.agentonaut.default_agent
        } else {
            $agent
        }

        validate-agent $cfg.profile $resolved_agent
        $"($cfg.agentonaut.podman.pod_prefix)-($resolved_agent)"
    }

    log info $"Stopping pod ($pod_name)..."

    try {
        podman pod stop $pod_name
        log info "Pod stopped."
    } catch {|err|
        log warning $err.msg
    }

    try {
        podman pod rm $pod_name
        log info "Pod removed."
    } catch {|err|
        log warning $err.msg
    }
}

# Resolve the deterministic container name (<pod_name>-<container_name>) for an MCP profile
export def "mcp-container" [
    mcp_id: string                  # MCP profile id (e.g. "docs-mcp-server")
    --agent: string = ""            # Agent id used when the MCP is a Local MCP (default: cfg.agentonaut.default_agent)
]: record -> string {
    let cfg = $in
    let mcp_profile = ($cfg.profile | profile get-nested "mcp" $mcp_id)
    let is_shared = ($mcp_profile | get --optional shared | default false)

    let pod_name = if $is_shared {
        $cfg.agentonaut.podman.shared_pod_name
    } else {
        let resolved_agent = if ($agent | is-empty) {
            $cfg.agentonaut.default_agent
        } else {
            $agent
        }

        validate-agent $cfg.profile $resolved_agent
        $"($cfg.agentonaut.podman.pod_prefix)-($resolved_agent)"
    }

    let container_id = ($mcp_profile | get --optional container | default "")
    let container_name = if ($container_id | is-not-empty) {
        let container_profile = ($cfg.profile | profile get-nested "container" $container_id)
        $container_profile | get --optional container_name | default $container_id
    } else {
        $mcp_id
    }

    $"($pod_name)-($container_name)"
}

#
# Private helpers
#

# Create a filesystem-safe directory name from an arbitrary path
def sanitize-path []: string -> string {
    str replace --regex '^/' ''
    | str replace --regex '[^a-zA-Z0-9._-]' '-' --all
    | str replace --regex '-+' '-' --all
    | str trim --char '-'
}

# Validate agent id against configured agent profiles
def validate-agent [
    profiles: record
    agent: string
]: nothing -> nothing {
    let agent_profiles = ($profiles | profile list-by-type "agent")
    let available_agents = ($agent_profiles | get id)

    if $agent not-in $available_agents {
        let agent_list = ($available_agents | str join ", ")
        error make {
            msg: $"Invalid agent: ($agent)"
            help: $"Valid agents: ($agent_list)"
        }
    }
}

# Normalize --add-workspace value from string, NUON list string, or list into a list
def parse-add-workspace [raw: any]: nothing -> list<any> {
    if ($raw | describe | str starts-with "string") {
        if ($raw | is-empty) {
            []
        } else {
            try {
                let parsed = ($raw | from nuon)
                if ($parsed | describe | str starts-with "list") {
                    $parsed
                } else {
                    [$raw]
                }
            } catch {
                [$raw]
            }
        }
    } else {
        $raw
    }
}

# Expand and validate Additional Workspace directories for container mounting
def resolve-additional-workspaces [dirs: list<any>]: nothing -> list<record> {
    $dirs | each {|dir|
        let expanded = ($dir | path expand)
        if not ($expanded | path exists) {
            error make {msg: $"Additional workspace does not exist: ($dir)"}
        }
        {
            host_path: $expanded
            container_path: $"/workspace/($expanded | sanitize-path)"
        }
    }
}

# Build MCP template records from configured MCP and container profiles
def resolve-mcps-data [
    profiles: record
    mcp_ids: list<string>
]: nothing -> list<record> {
    $mcp_ids | each {|mcp_id|
        let mcp_data = ($profiles | profile get-nested "mcp" $mcp_id)
        let container_id = ($mcp_data | get --optional container | default "")
        let container_data = if ($container_id | is-not-empty) {
            let container_profile = ($profiles | profile get-nested "container" $container_id)
            {
                args: ($container_profile | get --optional container_args | default [])
                container_name: ($container_profile | get --optional container_name | default $container_id)
            }
        } else {
            {args: [], container_name: $mcp_id}
        }

        $mcp_data
        | merge {
            local_id: $mcp_id
            container_name: $container_data.container_name
            args: $container_data.args
            shared: ($mcp_data | get --optional shared | default false)
        }
    }
}

# Build the full template data record directly from the structured cfg record
def build-template-data [
    cfg: record
    agent_profile: record
    container_profile: record
    container_name: string
    workspace_expanded: string
    additional_workspaces: list<record>
    mcps_data: list<record>
    dangerously_skip_permissions: bool
    model: string
    prompt: string
]: nothing -> record {
    let agent_config_path_expanded = (
        $agent_profile
        | get --optional config_path
        | default ""
        | if ($in | is-empty) { "" } else { $in | path expand }
    )

    let agent_config_mount_path = (
        if ($agent_config_path_expanded | is-not-empty) and ($agent_config_path_expanded | path exists) {
            $"($container_profile.home_path)/.($agent_profile.id).json"
        } else {
            ""
        }
    )

    let docs_paths = if ("docs" in $cfg) {
        let docs_base = ($cfg.docs.base_dir | path expand)
        let volumes_base = ($docs_base | path dirname | path join "volumes")
        {
            docs_mcp_server_data_path: ($volumes_base | path join "docs-mcp-server")
            offline_documentation_path: $docs_base
        }
    } else {
        {
            docs_mcp_server_data_path: ""
            offline_documentation_path: ""
        }
    }

    let local_mcps = ($mcps_data | where not shared)
    let shared_mcps = ($mcps_data | where shared)

    {
        agentonaut_podman_network: $cfg.agentonaut.podman.network
        agentonaut_podman_pod_prefix: $cfg.agentonaut.podman.pod_prefix
        agentonaut_podman_shared_pod_name: $cfg.agentonaut.podman.shared_pod_name
        kube_default_profile: $cfg.kube.default_profile
        kube_template_dir: $cfg.kube.template_dir
        agent_name: $agent_profile.id
        agent_data_path_host: ($agent_profile.data_path_host | path expand)
        agent_config_path: $agent_config_path_expanded
        agent_mcp_command: ($agent_profile | get --optional mcp_command | default "")
        agent_data_path_container: $agent_profile.data_path_container
        agent_workspace_env: "WORKSPACE"
        agent_config_mount_path: $agent_config_mount_path
        container_name: $container_name
        container_image: $container_profile.image_tag
        workspace_path: $workspace_expanded
        workspace_container_path: $"/workspace/($workspace_expanded | sanitize-path)"
        docs_mcp_server_data_path: $docs_paths.docs_mcp_server_data_path
        offline_documentation_path: $docs_paths.offline_documentation_path
        pod_name: $"($cfg.agentonaut.podman.pod_prefix)-($agent_profile.id)"
        mcps: $mcps_data
        local_mcps: $local_mcps
        shared_mcps: $shared_mcps
        additional_workspaces: $additional_workspaces
        agent_skip_permissions: $dangerously_skip_permissions
        agent_model: $model
        agent_prompt: $prompt
    }
}

# Render a Jinja2 Podman kube YAML template with minijinja-cli
def render-kube-template [
    template_path: path
    data: record
    output_path: path
]: nothing -> nothing {
    log debug $"Rendering template: ($template_path)"
    log debug $"Output path: ($output_path)"

    let template_dir = ($template_path | path dirname)
    let output_dir = ($output_path | path dirname)
    if not ($output_dir | path exists) {
        mkdir $output_dir
    }

    # Derive the temp TOML name from the output file so parallel renders do not collide
    let output_stem = ($output_path | path basename | str replace --regex '\.[^.]*$' '')
    let temp_data_path = ($output_dir | path join $"($output_stem)-data.toml")
    $data | to toml | save --force $temp_data_path

    let render_outcome = (
        try {
            let result = (
                ^minijinja-cli
                    "--safe-path" $template_dir
                    "--format" "toml"
                    "--autoescape=none"
                    "--output" $output_path
                    $template_path
                    $temp_data_path
                | complete
            )
            {ok: true, result: $result, err: ""}
        } catch {|err|
            {ok: false, result: null, err: $err.msg}
        }
    )

    rm --force $temp_data_path

    if not $render_outcome.ok {
        error make {
            msg: $"Failed to render template ($template_path): ($render_outcome.err)"
        }
    }

    if $render_outcome.result.exit_code != 0 {
        error make {
            msg: $"Failed to render template ($template_path): ($render_outcome.result.stderr | str trim)"
        }
    }

    log debug $"Template rendered to: ($output_path)"
}

# Start the Shared MCP Pod if it is not already running
def ensure-shared-pod [
    cfg: record
    template_data: record
]: nothing -> nothing {
    let pod_name = $cfg.agentonaut.podman.shared_pod_name

    if (podman pod exists $pod_name) {
        let state = (podman-pod-state $pod_name)

        if $state.exit_code == 0 and ($state.stdout | str trim) == "Running" {
            log info $"Shared MCP pod already running: ($pod_name)"
            return
        }

        log info $"Shared MCP pod exists but is not running, starting it: ($pod_name)"
        let start_result = (podman-pod-start $pod_name)

        if $start_result.exit_code != 0 {
            log error $"Failed to start existing shared MCP pod: ($start_result.stderr | str trim)"
            error make {msg: $"Failed to start shared MCP pod: ($pod_name)"}
        }

        log info $"Shared MCP pod started: ($pod_name)"
        return
    }

    log info $"Starting shared MCP pod: ($pod_name)"

    let template_path = (
        $cfg.root_path
        | path join $cfg.kube.template_dir $cfg.kube.shared_template
    )
    let tmp_file_path = ($cfg.kube.tmp_dir | path join "kube-shared.yaml")
    let shared_data = ($template_data | merge {mcps: $template_data.shared_mcps})

    render-kube-template $template_path $shared_data $tmp_file_path

    let play_result = (
        podman-kube-play $cfg.agentonaut.podman.network $tmp_file_path
    )

    if $play_result.exit_code != 0 {
        log error $"Failed to start shared MCP pod: ($play_result.stderr | str trim)"
        error make {msg: $"Failed to start shared MCP pod: ($pod_name)"}
    }

    log info $"Shared MCP pod started: ($pod_name)"
}

# Register Local and Shared MCPs in the running Agent container without shell interpolation
def register-mcps [
    template_data: record
    full_container_name: string
]: nothing -> nothing {
    let mcps = ($template_data | get --optional mcps | default [])

    if ($mcps | is-empty) {
        log info "No MCPs configured for this profile"
        return
    }

    log info $"Registering ($mcps | length) MCPs in container"

    let mcp_command_template = ($template_data | get --optional agent_mcp_command | default "")
    if ($mcp_command_template | is-empty) {
        log info $"Agent ($template_data.agent_name) does not support MCP registration, skipping"
        return
    }

    let container_workspace = $template_data.workspace_container_path
    let mcp_template_tokens = (
        $mcp_command_template
        | split row " "
        | where ($it | is-not-empty)
    )
    let mcp_cmd_base = ($mcp_template_tokens | first)
    mut registered_any = false

    for mcp in $mcps {
        log info $"Registering MCP: ($mcp.name) \(($mcp.transport)\)"

        # Remove any previous registration for the same name first
        podman-exec $container_workspace $full_container_name [$mcp_cmd_base "mcp" "remove" $mcp.name] | ignore

        # Substitute placeholders per argv token so special characters stay literal
        let mcp_args = (
            $mcp_template_tokens
            | each {|token|
                $token
                | str replace "{transport}" $mcp.transport
                | str replace "{name}" $mcp.name
                | str replace "{url}" $mcp.url
            }
        )

        let result = (podman-exec $container_workspace $full_container_name $mcp_args)

        if $result.exit_code == 0 {
            log info $"MCP registered: ($mcp.name)"
            $registered_any = true
        } else {
            log warning $"Failed to register MCP ($mcp.name): ($result.stderr | str trim)"
        }
    }

    # Restart container only when at least one MCP was registered to apply changes and refresh TTY
    if $registered_any {
        log info $"Restarting agent container to apply configuration: ($full_container_name)"
        let restart_result = (podman-restart $full_container_name)
        if $restart_result.exit_code != 0 {
            log error $"Failed to restart container: ($restart_result.stderr | str trim)"
        }
    }
}

#
# Podman adapter (temporary until Candidate 2 moves these into mod/podman)
#

def podman-pod-state [pod_name: string]: nothing -> record {
    ^podman pod inspect $pod_name "--format" "{{.State}}" | complete
}

def podman-pod-start [pod_name: string]: nothing -> record {
    ^podman pod start $pod_name | complete
}

def podman-kube-play [
    network: string
    yaml_path: string
    --replace
]: nothing -> record {
    if $replace {
        ^podman kube play "--replace" "--network" $network $yaml_path | complete
    } else {
        ^podman kube play "--network" $network $yaml_path | complete
    }
}

def podman-exec [
    workdir: string
    container_name: string
    args: list<string>
]: nothing -> record {
    ^podman exec "--workdir" $workdir $container_name ...$args | complete
}

def podman-restart [container_name: string]: nothing -> record {
    ^podman restart $container_name | complete
}

def podman-attach [container_name: string]: nothing -> nothing {
    log info $"Starting session in container: ($container_name)"
    ^podman exec "--tty" "--interactive" $container_name "/usr/local/bin/start.nu"
}
