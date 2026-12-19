const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use mcp

def create-podman-stub [stub_dir: path] {
    let stub_path = ($stub_dir | path join "podman")
    [
        "#!/bin/sh"
        "printf '%s\\n' \"$@\" >> \"$FAKE_PODMAN_LOG\""
        "printf '%s\\n' \"---\" >> \"$FAKE_PODMAN_LOG\""
        "exit 0"
    ]
    | str join "\n"
    | save --force $stub_path
    chmod +x $stub_path
}

@test
def "register skips cleanly when mcps list is empty" [] {
    mcp register {mcps: []}
}

@test
def "register passes workdir and special characters as literal arguments" [] {
    let tmp = (mktemp --directory)
    try {
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let pwn_marker = ($tmp | path join "pwned.txt")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        let cfg_data = {
            pod_name: "agentonaut-claude"
            container_name: "claude"
            workspace_path: "/tmp/my-project"
            agent_name: "claude"
            agent_mcp_command: "claude mcp add --transport {transport} {name} {url}"
            mcps: [
                {
                    name: $"bad; touch ($pwn_marker)"
                    transport: "http"
                    url: "http://localhost:8080/mcp"
                }
            ]
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
        } {
            mcp register $cfg_data
        }

        assert (not ($pwn_marker | path exists))
        let recorded = (open --raw $log_file | lines)
        assert ("--workdir" in $recorded)
        assert ("/workspace/tmp-my-project" in $recorded)
        assert ($"bad; touch ($pwn_marker)" in $recorded)
        assert ("restart" in $recorded)
        assert ("agentonaut-claude-claude" in $recorded)
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}
