const NU_LIB_DIRS = [(path self "../mod")]
const PROJECT_ROOT = (path self "..")

use std/assert
use std/testing *

use session

def with-temp-dir [action: closure] {
    let tmp = (mktemp --directory)
    try {
        do $action $tmp
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

def create-podman-stub [stub_dir: path] {
    let stub_path = ($stub_dir | path join "podman")
    [
        "#!/bin/sh"
        "if [ -n \"$FAKE_PODMAN_LOG\" ]; then"
        "    first=1"
        "    for arg in \"$@\"; do"
        "        if [ \"$first\" = \"1\" ]; then"
        "            printf '%s' \"$arg\" >> \"$FAKE_PODMAN_LOG\""
        "            first=0"
        "        else"
        "            printf '\\t%s' \"$arg\" >> \"$FAKE_PODMAN_LOG\""
        "        fi"
        "    done"
        "    printf '\\n' >> \"$FAKE_PODMAN_LOG\""
        "fi"
        "if [ \"$1\" = \"network\" ] && [ \"$2\" = \"exists\" ]; then"
        "    if [ \"${FAKE_NETWORK_EXISTS:-true}\" = \"true\" ]; then"
        "        exit 0"
        "    fi"
        "    exit 1"
        "fi"
        "if [ \"$1\" = \"pod\" ] && [ \"$2\" = \"exists\" ]; then"
        "    if [ \"${FAKE_SHARED_POD_EXISTS:-false}\" = \"true\" ] && [ \"$3\" = \"${FAKE_SHARED_POD_NAME:-agentonaut-shared}\" ]; then"
        "        exit 0"
        "    fi"
        "    exit 1"
        "fi"
        "if [ \"$1\" = \"pod\" ] && [ \"$2\" = \"inspect\" ]; then"
        "    printf '%s\\n' \"${FAKE_SHARED_POD_STATE:-Running}\""
        "    exit 0"
        "fi"
        "if [ \"$1\" = \"pod\" ] && [ \"$2\" = \"start\" ]; then"
        "    if [ \"${FAKE_POD_START_MODE:-ok}\" = \"fail\" ]; then"
        "        echo \"pod start failed\" >&2"
        "        exit 1"
        "    fi"
        "    exit 0"
        "fi"
        "if [ \"$1\" = \"pod\" ] && [ \"$2\" = \"stop\" ]; then"
        "    if [ \"${FAKE_POD_STOP_MODE:-ok}\" = \"fail\" ]; then"
        "        echo \"pod stop failed\" >&2"
        "        exit 1"
        "    fi"
        "    exit 0"
        "fi"
        "if [ \"$1\" = \"kube\" ] && [ \"$2\" = \"play\" ]; then"
        "    is_replace=0"
        "    for arg in \"$@\"; do"
        "        if [ \"$arg\" = \"--replace\" ]; then"
        "            is_replace=1"
        "        fi"
        "    done"
        "    if [ \"${FAKE_KUBE_PLAY_MODE:-ok}\" = \"fail-agent\" ] && [ \"$is_replace\" = \"1\" ]; then"
        "        echo \"agent kube play failed\" >&2"
        "        exit 1"
        "    fi"
        "    if [ \"${FAKE_KUBE_PLAY_MODE:-ok}\" = \"fail-shared\" ] && [ \"$is_replace\" = \"0\" ]; then"
        "        echo \"shared kube play failed\" >&2"
        "        exit 1"
        "    fi"
        "    exit 0"
        "fi"
        "if [ \"$1\" = \"exec\" ]; then"
        "    is_tty=0"
        "    is_mcp_add=0"
        "    for arg in \"$@\"; do"
        "        if [ \"$arg\" = \"--tty\" ]; then"
        "            is_tty=1"
        "        fi"
        "        if [ \"$arg\" = \"add\" ]; then"
        "            is_mcp_add=1"
        "        fi"
        "    done"
        "    if [ \"$is_tty\" = \"1\" ] && [ \"${FAKE_ATTACH_MODE:-ok}\" = \"fail\" ]; then"
        "        echo \"attach failed\" >&2"
        "        exit 42"
        "    fi"
        "    if [ \"$is_mcp_add\" = \"1\" ] && [ \"${FAKE_MCP_ADD_MODE:-ok}\" = \"fail\" ]; then"
        "        echo \"mcp add failed\" >&2"
        "        exit 1"
        "    fi"
        "    exit 0"
        "fi"
        "exit 0"
    ]
    | str join "\n"
    | save --force $stub_path
    chmod +x $stub_path
}

def read-podman-calls [log_file: path]: nothing -> list<list<string>> {
    if not ($log_file | path exists) {
        return []
    }
    open --raw $log_file
    | lines
    | where ($it | is-not-empty)
    | each {|line| $line | split row "\t" }
}

def build-test-cfg [
    tmp: path
    --agent-config-path: string = ""
    --mcp-name-nushell: string = "mcp-nushell"
    --mcp-container-name-nushell: string = "mcp-nushell"
    --mcp-container-name-docs: string = "docs-mcp-server"
    --agent-container-name: string = "claude-code"
]: nothing -> record {
    let agent_data_host = ($tmp | path join "agent-data" "claude")
    let agent_no_mcp_host = ($tmp | path join "agent-data" "minimal-agent")
    let docs_base = ($tmp | path join "offline-docs")
    let tmp_dir = ($tmp | path join "kube-out")
    mkdir $agent_data_host $agent_no_mcp_host $docs_base

    {
        root_path: $PROJECT_ROOT
        agentonaut: {
            default_agent: "claude"
            podman: {
                network: "test-network"
                pod_prefix: "testpod"
                shared_pod_name: "testpod-shared"
            }
        }
        kube: {
            default_profile: "minimal"
            tmp_dir: $tmp_dir
            template_dir: "conf/kube/templates"
            shared_template: "shared-pod.yaml.j2"
        }
        docs: {
            base_dir: $docs_base
        }
        profile: {
            agent: {
                claude: {
                    container: "claude"
                    data_path_host: $agent_data_host
                    data_path_container: "/home/claude/.claude"
                    config_path: $agent_config_path
                    mcp_command: "claude mcp add --transport {transport} {name} {url}"
                }
                nomcp: {
                    container: "nomcp"
                    data_path_host: $agent_no_mcp_host
                    data_path_container: "/home/nomcp/.state"
                }
            }
            kube: {
                minimal: {
                    description: "Agent only"
                    mcp_profiles: []
                }
                full: {
                    description: "Local and shared MCPs"
                    mcp_profiles: ["nushell", "docs-mcp-server"]
                }
                local_only: {
                    description: "Local MCP only"
                    mcp_profiles: ["nushell"]
                }
            }
            mcp: {
                nushell: {
                    container: "mcp-nushell"
                    name: $mcp_name_nushell
                    transport: "http"
                    shared: false
                    url: "http://mcp-nushell:8001/mcp"
                }
                "docs-mcp-server": {
                    container: "docs-mcp-server"
                    name: "docs-mcp-server"
                    transport: "http"
                    shared: true
                    url: "http://testpod-shared:6280/mcp"
                }
            }
            container: {
                claude: {
                    image_tag: "localhost/claude-code:latest"
                    container_name: $agent_container_name
                    home_path: "/home/claude"
                }
                nomcp: {
                    image_tag: "localhost/nomcp:latest"
                    home_path: "/home/nomcp"
                }
                "mcp-nushell": {
                    image_tag: "localhost/mcp-nushell:latest"
                    container_name: $mcp_container_name_nushell
                    container_args: ["--mcp", "--mcp-transport", "http", "--mcp-port", "8001"]
                }
                "docs-mcp-server": {
                    image_tag: "localhost/docs-mcp-server:latest"
                    container_name: $mcp_container_name_docs
                    container_args: ["--protocol", "http", "--port", "6280"]
                }
            }
        }
    }
}

def sanitize-expected []: string -> string {
    str replace --regex '^/' ''
    | str replace --regex '[^a-zA-Z0-9._-]' '-' --all
    | str replace --regex '-+' '-' --all
    | str trim --char '-'
}

#
# 1. Validation before side effects
#

@test
def "launch rejects unknown agent, missing workspace, and missing additional workspace before podman calls" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        mkdir $stub_dir $ws
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
        } {
            assert error { $cfg | session launch $ws --agent "unknown-agent" }
            assert error { $cfg | session launch ($tmp | path join "missing-ws") }
            assert error { $cfg | session launch $ws --add-workspace [($tmp | path join "missing-extra")] }
            assert error { $cfg | session launch $ws --profile "unknown-profile" }
        }

        assert equal (read-podman-calls $log_file | length) 0
        assert (not ($cfg.kube.tmp_dir | path exists))
    }
}

#
# 2. Real template rendering and lifecycle
#

@test
def "launch renders agent and shared pod manifests with sanitized paths and removes temp toml" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "my workspace_1.0")
        let extra_one = ($tmp | path join "extra one")
        let extra_two = ($tmp | path join "extra_two.dir")
        let config_file = ($tmp | path join "claude.json")
        mkdir $stub_dir $ws $extra_one $extra_two
        "{}" | save --force $config_file
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp --agent-config-path $config_file)
        let ws_with_slashes = $"($ws)//"
        let nuon_extras = ([$extra_one $extra_two] | to nuon)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_SHARED_POD_EXISTS: "false"
            FAKE_SHARED_POD_NAME: "testpod-shared"
        } {
            (
                $cfg
                | session launch
                    $ws_with_slashes
                    --profile "full"
                    --add-workspace $nuon_extras
                    --dangerously-skip-permissions
                    --model "test-model"
                    --prompt "run check"
            )
        }

        let agent_yaml_path = ($cfg.kube.tmp_dir | path join "kube-claude.yaml")
        let shared_yaml_path = ($cfg.kube.tmp_dir | path join "kube-shared.yaml")
        assert ($agent_yaml_path | path exists)
        assert ($shared_yaml_path | path exists)

        # Temporary TOML data files must be removed after rendering
        let leftover_toml = (ls $cfg.kube.tmp_dir | where { $in.name | str ends-with "-data.toml" })
        assert equal ($leftover_toml | length) 0

        let agent_manifest = (open --raw $agent_yaml_path | from yaml)
        let shared_manifest = (open --raw $shared_yaml_path | from yaml)

        assert equal $agent_manifest.metadata.name "testpod-claude"
        assert equal $shared_manifest.metadata.name "testpod-shared"

        let agent_container_names = ($agent_manifest.spec.containers | get name)
        let shared_container_names = ($shared_manifest.spec.containers | get name)
        assert ("claude-code" in $agent_container_names)
        assert ("mcp-nushell" in $agent_container_names)
        assert (not ("docs-mcp-server" in $agent_container_names))
        assert equal $shared_container_names ["docs-mcp-server"]

        let expected_ws = $"/workspace/($ws | sanitize-expected)"
        let expected_extra_one = $"/workspace/($extra_one | sanitize-expected)"
        let expected_extra_two = $"/workspace/($extra_two | sanitize-expected)"
        let agent_container = ($agent_manifest.spec.containers | where name == "claude-code" | first)
        let env_map = ($agent_container.env | reduce --fold {} {|row, acc| $acc | insert $row.name $row.value })

        assert equal $agent_container.workingDir $expected_ws
        assert equal $env_map.WORKSPACE $expected_ws
        assert equal $env_map.WORKSPACE_ADDITIONAL $"($expected_extra_one):($expected_extra_two)"
        assert equal $env_map.AGENT_SKIP_PERMISSIONS "true"
        assert equal $env_map.AGENT_MODEL "test-model"
        assert equal $env_map.AGENT_PROMPT "run check"

        let mount_names = ($agent_container.volumeMounts | get name)
        assert ("agent-config" in $mount_names)

        # Agent Pod is torn down; Shared MCP Pod is never stopped or removed
        let calls = (read-podman-calls $log_file)
        assert ($calls | any {|c| $c == ["pod" "stop" "testpod-claude"] })
        assert ($calls | any {|c| $c == ["pod" "rm" "testpod-claude"] })
        assert (not ($calls | any {|c| $c == ["pod" "stop" "testpod-shared"] }))
        assert (not ($calls | any {|c| $c == ["pod" "rm" "testpod-shared"] }))
    }
}

@test
def "launch accepts add-workspace as single string and omits agent config mount when file is absent" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        let extra = ($tmp | path join "single extra")
        let missing_config = ($tmp | path join "nonexistent.json")
        mkdir $stub_dir $ws $extra
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp --agent-config-path $missing_config)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
        } {
            $cfg | session launch $ws --add-workspace $extra
        }

        let agent_manifest = (open --raw ($cfg.kube.tmp_dir | path join "kube-claude.yaml") | from yaml)
        let agent_container = ($agent_manifest.spec.containers | where name == "claude-code" | first)
        let env_map = ($agent_container.env | reduce --fold {} {|row, acc| $acc | insert $row.name $row.value })

        assert equal $env_map.WORKSPACE_ADDITIONAL $"/workspace/($extra | sanitize-expected)"
        let mount_names = ($agent_container.volumeMounts | get name)
        assert (not ("agent-config" in $mount_names))
    }
}

@test
def "launch merges config add_workspace with cli paths and skips missing config paths" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        let from_config = ($tmp | path join "from-config")
        let from_cli = ($tmp | path join "from-cli")
        mkdir $stub_dir $ws $from_config $from_cli
        create-podman-stub $stub_dir

        let cfg = (
            build-test-cfg $tmp
            | upsert agentonaut.add_workspace [
                $from_config
                ($tmp | path join "missing-from-config")
                $ws
            ]
        )

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
        } {
            $cfg | session launch $ws --add-workspace [$from_cli $from_config]
        }

        let agent_manifest = (open --raw ($cfg.kube.tmp_dir | path join "kube-claude.yaml") | from yaml)
        let host_paths = (
            $agent_manifest.spec.volumes
            | where name starts-with "workspace-additional-"
            | get hostPath.path
        )

        assert equal $host_paths [$from_config $from_cli]
    }
}

#
# 3. Shared MCP Pod reuse and restart
#

@test
def "launch reuses running shared pod without playing or starting it" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        mkdir $stub_dir $ws
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_SHARED_POD_EXISTS: "true"
            FAKE_SHARED_POD_STATE: "Running"
            FAKE_SHARED_POD_NAME: "testpod-shared"
        } {
            $cfg | session launch $ws --profile "full"
        }

        let calls = (read-podman-calls $log_file)
        assert (not ($calls | any {|c| ($c | first) == "kube" and ($c | last | str ends-with "kube-shared.yaml") }))
        assert (not ($calls | any {|c| $c == ["pod" "start" "testpod-shared"] }))
    }
}

@test
def "launch starts stopped shared pod without playing shared yaml" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        mkdir $stub_dir $ws
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_SHARED_POD_EXISTS: "true"
            FAKE_SHARED_POD_STATE: "Exited"
            FAKE_SHARED_POD_NAME: "testpod-shared"
        } {
            $cfg | session launch $ws --profile "full"
        }

        let calls = (read-podman-calls $log_file)
        assert ($calls | any {|c| $c == ["pod" "start" "testpod-shared"] })
        assert (not ($calls | any {|c| ($c | first) == "kube" and ($c | last | str ends-with "kube-shared.yaml") }))
    }
}

#
# 4. MCP registration: shell safety, restart gating, and agent without mcp_command
#

@test
def "launch passes special characters in mcp name literally and restarts container on success" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        let marker = ($tmp | path join "pwned.txt")
        mkdir $stub_dir $ws
        create-podman-stub $stub_dir

        let injected_name = $"bad; touch ($marker)"
        let cfg = (build-test-cfg $tmp --mcp-name-nushell $injected_name)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_MCP_ADD_MODE: "ok"
        } {
            $cfg | session launch $ws --profile "local_only"
        }

        assert (not ($marker | path exists))
        let calls = (read-podman-calls $log_file)
        assert ($calls | any {|c| ($injected_name in $c) and ("add" in $c) })
        assert ($calls | any {|c| $c == ["restart" "testpod-claude-claude-code"] })
    }
}

@test
def "launch skips container restart when all mcp registrations fail" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        mkdir $stub_dir $ws
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_MCP_ADD_MODE: "fail"
        } {
            $cfg | session launch $ws --profile "local_only"
        }

        let calls = (read-podman-calls $log_file)
        assert (not ($calls | any {|c| ($c | first) == "restart" }))
    }
}

@test
def "launch skips mcp registration when agent has no mcp_command" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        mkdir $stub_dir $ws
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
        } {
            $cfg | session launch $ws --agent "nomcp" --profile "local_only"
        }

        let calls = (read-podman-calls $log_file)
        assert (not ($calls | any {|c| ("add" in $c) or ("remove" in $c) }))
        assert (not ($calls | any {|c| ($c | first) == "restart" }))
    }
}

#
# 5. Guaranteed teardown on attach failure
#

@test
def "launch tears down only agent pod and rethrows error when attach fails" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        mkdir $stub_dir $ws
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_ATTACH_MODE: "fail"
            FAKE_SHARED_POD_EXISTS: "true"
            FAKE_SHARED_POD_STATE: "Running"
            FAKE_SHARED_POD_NAME: "testpod-shared"
        } {
            assert error { $cfg | session launch $ws --profile "full" }
        }

        let calls = (read-podman-calls $log_file)
        assert ($calls | any {|c| $c == ["pod" "stop" "testpod-claude"] })
        assert ($calls | any {|c| $c == ["pod" "rm" "testpod-claude"] })
        assert (not ($calls | any {|c| $c == ["pod" "stop" "testpod-shared"] }))
        assert (not ($calls | any {|c| $c == ["pod" "rm" "testpod-shared"] }))
    }
}

#
# 6. No teardown on kube play failure
#

@test
def "launch does not tear down pod when agent kube play fails" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let ws = ($tmp | path join "ws")
        mkdir $stub_dir $ws
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_KUBE_PLAY_MODE: "fail-agent"
        } {
            assert error { $cfg | session launch $ws --profile "minimal" }
        }

        let calls = (read-podman-calls $log_file)
        assert (not ($calls | any {|c| ($c | length) >= 2 and ($c | take 2) == ["pod" "stop"] }))
        assert (not ($calls | any {|c| ($c | length) >= 2 and ($c | take 2) == ["pod" "rm"] }))
    }
}

#
# 7. session abort
#

@test
def "abort validates flags and removes target pod even if stop fails" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        let cfg = (build-test-cfg $tmp)

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_POD_STOP_MODE: "fail"
        } {
            assert error { $cfg | session abort --shared --agent "claude" }
            assert error { $cfg | session abort --agent "unknown-agent" }
            $cfg | session abort
            $cfg | session abort --agent "nomcp"
            $cfg | session abort --shared
        }

        let calls = (read-podman-calls $log_file)
        assert ($calls | any {|c| $c == ["pod" "stop" "testpod-claude"] })
        assert ($calls | any {|c| $c == ["pod" "rm" "testpod-claude"] })
        assert ($calls | any {|c| $c == ["pod" "stop" "testpod-nomcp"] })
        assert ($calls | any {|c| $c == ["pod" "rm" "testpod-nomcp"] })
        assert ($calls | any {|c| $c == ["pod" "stop" "testpod-shared"] })
        assert ($calls | any {|c| $c == ["pod" "rm" "testpod-shared"] })
    }
}

#
# 8. session mcp-container
#

@test
def "mcp-container resolves shared and local MCP container names" [] {
    with-temp-dir {|tmp|
        let cfg = (
            build-test-cfg $tmp
                --mcp-container-name-docs "custom-docs"
                --mcp-container-name-nushell "custom-nushell"
        )

        assert equal ($cfg | session mcp-container "docs-mcp-server") "testpod-shared-custom-docs"
        assert equal ($cfg | session mcp-container "nushell") "testpod-claude-custom-nushell"
        assert equal ($cfg | session mcp-container "nushell" --agent "nomcp") "testpod-nomcp-custom-nushell"
        assert error { $cfg | session mcp-container "nushell" --agent "unknown-agent" }
    }
}
