const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use cfg

def with-temp-dir [action: closure] {
    let tmp = (mktemp --directory)
    try {
        do $action $tmp
    } catch {|err|
        rm --recursive --force $tmp
        error make $err.raw
    }
    rm --recursive --force $tmp
}

#
# locate precedence chain
#

@test
def "locate prefers explicit config over all other levels" [] {
    with-temp-dir {|tmp|
        let root_dir = ($tmp | path join "root")
        let conf_dir = ($root_dir | path join "conf")
        let xdg_dir = ($tmp | path join "xdg")
        let user_dir = ($xdg_dir | path join "testcfgapp")
        let explicit_file = ($tmp | path join "custom.toml")
        mkdir $conf_dir $user_dir
        "[level]\nsource = \"project\"\n" | save --force ($conf_dir | path join "config.toml")
        "[level]\nsource = \"user\"\n" | save --force ($user_dir | path join "config.toml")
        "[level]\nsource = \"skeleton\"\n" | save --force ($conf_dir | path join "config.skel.toml")
        "[level]\nsource = \"explicit\"\n" | save --force $explicit_file

        let result = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg locate "testcfgapp" --root-path $root_dir --config $explicit_file
            }
        )
        assert equal $result.path $explicit_file
        assert equal $result.source "explicit"
        assert equal ($result.candidates | length) 1
        assert equal ($result.candidates | first | get exists) true
    }
}

@test
def "locate returns null when explicit config does not exist" [] {
    with-temp-dir {|tmp|
        let missing = ($tmp | path join "missing.toml")
        let result = (cfg locate "testcfgapp" --config $missing)
        assert equal $result.path null
        assert equal $result.source null
        assert equal ($result.candidates | length) 1
        assert equal ($result.candidates | first | get source) "explicit"
        assert equal ($result.candidates | first | get exists) false
    }
}

@test
def "locate follows project over user over skeleton precedence" [] {
    with-temp-dir {|tmp|
        let root_dir = ($tmp | path join "root")
        let conf_dir = ($root_dir | path join "conf")
        let xdg_dir = ($tmp | path join "xdg")
        let user_dir = ($xdg_dir | path join "testcfgapp")
        let project_file = ($conf_dir | path join "config.toml")
        let user_file = ($user_dir | path join "config.toml")
        let skel_file = ($conf_dir | path join "config.skel.toml")
        mkdir $conf_dir $user_dir

        "[level]\nsource = \"skeleton\"\n" | save --force $skel_file
        let hit_skel = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg locate "testcfgapp" --root-path $root_dir
            }
        )
        assert equal $hit_skel.path $skel_file
        assert equal $hit_skel.source "skeleton"

        "[level]\nsource = \"user\"\n" | save --force $user_file
        let hit_user = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg locate "testcfgapp" --root-path $root_dir
            }
        )
        assert equal $hit_user.path $user_file
        assert equal $hit_user.source "user"

        "[level]\nsource = \"project\"\n" | save --force $project_file
        let hit_project = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg locate "testcfgapp" --root-path $root_dir
            }
        )
        assert equal $hit_project.path $project_file
        assert equal $hit_project.source "project"
    }
}

@test
def "locate omits project and skeleton candidates when root-path is omitted" [] {
    with-temp-dir {|tmp|
        let xdg_dir = ($tmp | path join "xdg")
        let result = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg locate "testcfgapp"
            }
        )
        let sources = ($result.candidates | get source)
        assert equal $sources ["user" "system"]
        assert equal $result.path null
        assert equal $result.source null
        assert ($result.candidates | all {|c| not $c.exists })
    }
}

@test
def "locate returns all candidates without error when no file exists" [] {
    with-temp-dir {|tmp|
        let root_dir = ($tmp | path join "root")
        let xdg_dir = ($tmp | path join "xdg")
        let result = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg locate "testcfgapp" --root-path $root_dir
            }
        )
        assert equal $result.path null
        assert equal $result.source null
        assert equal ($result.candidates | get source) ["project" "user" "system" "skeleton"]
        assert ($result.candidates | all {|c| not $c.exists })
    }
}

@test
def "locate falls back to HOME/.config when XDG_CONFIG_HOME is empty or unset" [] {
    with-temp-dir {|tmp|
        let fake_home = ($tmp | path join "home")
        let expected_user = ($fake_home | path join ".config" "testcfgapp" "config.toml")
        mkdir ($expected_user | path dirname)
        "[app]\nname = \"demo\"\n" | save --force $expected_user

        let with_empty = (
            with-env {HOME: $fake_home, XDG_CONFIG_HOME: ""} {
                cfg locate "testcfgapp"
            }
        )
        assert equal $with_empty.path $expected_user
        assert equal $with_empty.source "user"

        let with_unset = (
            with-env {HOME: $fake_home} {
                hide-env --ignore-errors XDG_CONFIG_HOME
                cfg locate "testcfgapp"
            }
        )
        assert equal $with_unset.path $expected_user
        assert equal $with_unset.source "user"
    }
}

@test
def "locate rejects empty app_name or empty name" [] {
    assert error { cfg locate "" }
    assert error { cfg locate "testcfgapp" --name "" }
}

#
# load, root_path, and error cases
#

@test
def "load parses toml record and sets root_path only when provided" [] {
    with-temp-dir {|tmp|
        let root_dir = ($tmp | path join "root")
        let conf_dir = ($root_dir | path join "conf")
        let xdg_dir = ($tmp | path join "xdg")
        mkdir $conf_dir
        "[chat]\nbase_path = \"/tmp/chat\"\n" | save --force ($conf_dir | path join "config.toml")

        let with_root = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg load "testcfgapp" --root-path $root_dir
            }
        )
        assert equal $with_root.chat.base_path "/tmp/chat"
        assert equal $with_root.root_path $root_dir

        let without_root = (
            cfg load "testcfgapp" --config ($conf_dir | path join "config.toml")
        )
        assert equal $without_root.chat.base_path "/tmp/chat"
        assert (not ("root_path" in $without_root))
    }
}

@test
def "load errors with checked candidates when config is missing" [] {
    with-temp-dir {|tmp|
        let root_dir = ($tmp | path join "root")
        let xdg_dir = ($tmp | path join "xdg")
        let outcome = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                try {
                    cfg load "testcfgapp" --root-path $root_dir
                    {failed: false, msg: "", help: ""}
                } catch {|err|
                    {failed: true, msg: $err.msg, help: ($err.details.help? | default "")}
                }
            }
        )
        assert equal $outcome.failed true
        assert ($outcome.msg | str contains "testcfgapp")
        assert ($outcome.help | str contains "project:")
        assert ($outcome.help | str contains "user:")
        assert ($outcome.help | str contains "system:")
        assert ($outcome.help | str contains "skeleton:")
    }
}

@test
def "load errors on invalid toml and missing explicit config" [] {
    with-temp-dir {|tmp|
        let bad_file = ($tmp | path join "bad.toml")
        "not = [valid toml" | save --force $bad_file
        assert error { cfg load "testcfgapp" --config $bad_file }
        assert error { cfg load "testcfgapp" --config ($tmp | path join "nope.toml") }
    }
}

#
# load --env-overrides
#

@test
def "load applies env overrides for existing and missing nested paths" [] {
    with-temp-dir {|tmp|
        let cfg_file = ($tmp | path join "config.toml")
        [
            "[agentonaut.podman]"
            "network = \"default-net\""
            "pod_prefix = \"testpod\""
        ]
        | str join "\n"
        | save --force $cfg_file

        let loaded = (
            with-env {
                TESTAPP_CHAT_BASE_PATH: "/override/chat"
                TESTAPP_PODMAN_NETWORK: "custom-net"
                TESTAPP_EMPTY_VAR: ""
            } {
                cfg load "testcfgapp" --config $cfg_file --env-overrides {
                    TESTAPP_CHAT_BASE_PATH: "chat.base_path"
                    TESTAPP_PODMAN_NETWORK: "agentonaut.podman.network"
                    TESTAPP_UNSET_VAR: "agentonaut.podman.pod_prefix"
                    TESTAPP_EMPTY_VAR: "extra.empty"
                }
            }
        )
        assert equal $loaded.chat.base_path "/override/chat"
        assert equal $loaded.agentonaut.podman.network "custom-net"
        assert equal $loaded.agentonaut.podman.pod_prefix "testpod"
        assert (not ("extra" in $loaded))
    }
}

#
# load recursive tilde expansion
#

@test
def "load expands tilde strings recursively and preserves other values" [] {
    with-temp-dir {|tmp|
        let fake_home = ($tmp | path join "home")
        let cfg_file = ($tmp | path join "config.toml")
        [
            "[paths]"
            "root = \"~\""
            "sub = \"~/sub/dir\""
            "relative = \"container/custom/claude\""
            "short_rel = \"nushell\""
            "container_abs = \"/home/claude\""
            "other_user = \"~otheruser/foo\""
            "list_vals = [\"~\", \"~/item\", \"relative/path\", 42, true]"
            "count = 7"
            "enabled = true"
            "ratio = 1.5"
            ""
            "[[mounts]]"
            "source = \"~/data\""
            "target = \"/data\""
        ]
        | str join "\n"
        | save --force $cfg_file

        let loaded = (
            with-env {
                HOME: $fake_home
                TESTAPP_CHAT_BASE_PATH: "~/MyChat"
            } {
                cfg load "testcfgapp" --config $cfg_file --env-overrides {
                    TESTAPP_CHAT_BASE_PATH: "chat.base_path"
                }
            }
        )
        assert equal $loaded.paths.root $fake_home
        assert equal $loaded.paths.sub ($fake_home | path join "sub" "dir")
        assert equal $loaded.paths.relative "container/custom/claude"
        assert equal $loaded.paths.short_rel "nushell"
        assert equal $loaded.paths.container_abs "/home/claude"
        assert equal $loaded.paths.other_user "~otheruser/foo"
        assert equal $loaded.paths.list_vals [
            $fake_home
            ($fake_home | path join "item")
            "relative/path"
            42
            true
        ]
        assert equal $loaded.paths.count 7
        assert equal $loaded.paths.enabled true
        assert equal $loaded.paths.ratio 1.5
        assert equal ($loaded.mounts | first | get source) ($fake_home | path join "data")
        assert equal ($loaded.mounts | first | get target) "/data"
        assert equal $loaded.chat.base_path ($fake_home | path join "MyChat")
    }
}

#
# setup idempotency and error cases
#

@test
def "setup copies skeleton once and preserves user edits on second call" [] {
    with-temp-dir {|tmp|
        let root_dir = ($tmp | path join "root")
        let conf_dir = ($root_dir | path join "conf")
        let xdg_dir = ($tmp | path join "xdg")
        mkdir $conf_dir
        "[app]\nname = \"demo\"\n" | save --force ($conf_dir | path join "config.skel.toml")

        let first_run = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg setup "testcfgapp" $root_dir
            }
        )
        assert equal $first_run.created true
        assert ($first_run.path | path exists)
        assert equal (open --raw $first_run.path) "[app]\nname = \"demo\"\n"

        "[app]\nname = \"customized\"\n" | save --force $first_run.path
        rm ($conf_dir | path join "config.skel.toml")

        let second_run = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg setup "testcfgapp" $root_dir
            }
        )
        assert equal $second_run.created false
        assert equal $second_run.path $first_run.path
        assert equal (open --raw $first_run.path) "[app]\nname = \"customized\"\n"
    }
}

@test
def "setup errors when target is missing and skeleton does not exist" [] {
    with-temp-dir {|tmp|
        let root_dir = ($tmp | path join "root")
        let xdg_dir = ($tmp | path join "xdg")
        mkdir $root_dir

        with-env {XDG_CONFIG_HOME: $xdg_dir} {
            assert error { cfg setup "testcfgapp" $root_dir }
        }
    }
}

#
# profile get and profile list (in-memory)
#

@test
def "profile get returns entry with id and type injected" [] {
    let sample_cfg = {
        profile: {
            container: {
                claude: {description: "Claude container"}
                alpha: {description: "Alpha container"}
            }
        }
    }
    let result = ($sample_cfg | cfg profile get "container" "claude")
    assert equal $result.id "claude"
    assert equal $result.type "container"
    assert equal $result.description "Claude container"
}

@test
def "profile get errors on missing kind and missing id with sorted valid ids" [] {
    let sample_cfg = {
        profile: {
            agent: {
                opencode: {container: "opencode"}
                antigravity: {container: "antigravity"}
                claude: {container: "claude"}
            }
        }
    }

    assert error { $sample_cfg | cfg profile get "missing_kind" "claude" }

    let outcome = (
        try {
            $sample_cfg | cfg profile get "agent" "unknown"
            {failed: false, msg: "", help: ""}
        } catch {|err|
            {failed: true, msg: $err.msg, help: ($err.details.help? | default "")}
        }
    )
    assert equal $outcome.failed true
    assert equal $outcome.msg "Profile not found: agent.unknown"
    assert equal $outcome.help "Valid agent profiles: antigravity, claude, opencode"
}

@test
def "profile list returns id-sorted table and empty list when missing" [] {
    let sample_cfg = {
        profile: {
            container: {
                claude: {origin: "local", description: "Claude"}
                antigravity: {origin: "local", description: "Antigravity"}
                contrib: {origin: "upstream", description: "Contrib"}
            }
        }
    }

    let rows = ($sample_cfg | cfg profile list "container")
    assert equal ($rows | get id) ["antigravity" "claude" "contrib"]
    assert ($rows | all {|r| $r.type == "container" })
    assert equal ($rows | where origin == "upstream" | get id) ["contrib"]
    assert equal ({} | cfg profile list "container") []
    assert equal ($sample_cfg | cfg profile list "missing_kind") []
    assert error { {profile: {container: {bad: "not-a-record"}}} | cfg profile list "container" }
}
