const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use cfg

# Shared fixture: a nested config record as produced by cfg init
@before-each
def setup [] {
    {
        config: {
            "chat.base_path": "/tmp/chat"
            "chat.history_limit": 100
            "agent.claude.id": "claude"
            "agent.claude.type": "container"
            "agent.claude.yaml_file": "claude.yaml"
            "agent.antigravity.id": "antigravity"
            "agent.antigravity.type": "container"
            "agent.antigravity.yaml_file": "antigravity.yaml"
            "mcp.nushell.id": "nushell"
            "mcp.nushell.type": "mcp"
            "mcp.nushell.container": "mcp-nushell"
        }
    }
}

#
# unfold
#

@test
def "unfold flattens nested record to dot-notation" [] {
    let result = (cfg unfold {chat: {base_path: "/tmp", limit: 10}})
    assert equal $result."chat.base_path" "/tmp"
    assert equal $result."chat.limit" 10
}

@test
def "unfold sorts keys alphabetically" [] {
    let result = (cfg unfold {b: 2 a: 1})
    assert equal ($result | columns | first) "a"
}

@test
def "unfold handles list values with index keys" [] {
    let result = (cfg unfold {items: ["x" "y"]})
    assert equal $result."items.0" "x"
    assert equal $result."items.1" "y"
}

@test
def "unfold returns empty record for empty input" [] {
    assert equal (cfg unfold {}) {}
}

#
# extract
#

@test
def "extract returns exact key match" []: record -> nothing {
    let result = ($in.config | cfg extract "chat.base_path")
    assert equal $result."chat.base_path" "/tmp/chat"
}

@test
def "extract returns empty record when key not found" []: record -> nothing {
    assert equal ($in.config | cfg extract "nonexistent") {}
}

@test
def "extract with starts-with returns matching keys" []: record -> nothing {
    let result = ($in.config | cfg extract --starts-with "chat")
    assert equal ($result | columns | length) 2
}

@test
def "extract with ends-with returns matching keys" []: record -> nothing {
    let result = ($in.config | cfg extract --ends-with "yaml_file")
    assert equal ($result | columns | length) 2
}

@test
def "extract with contains returns matching keys" []: record -> nothing {
    let result = ($in.config | cfg extract --contains "claude")
    assert equal ($result | columns | length) 3
}

@test
def "extract with regex returns matching keys" []: record -> nothing {
    let result = ($in.config | cfg extract --regex '^agent\.')
    assert equal ($result | columns | length) 6
}

@test
def "extract with output-separator replaces dots in output keys" []: record -> nothing {
    let result = ($in.config | cfg extract --output-separator "_" "chat.base_path")
    assert ($result has "chat_base_path")
}

#
# extract nested
#

@test
def "extract nested returns fields stripped of section prefix" []: record -> nothing {
    let result = ($in.config | cfg extract nested "agent" "claude")
    assert equal ($result | columns | length) 3
    assert equal $result.id "claude"
    assert equal $result.type "container"
    assert equal $result.yaml_file "claude.yaml"
}

@test
def "extract nested applies output-separator" []: record -> nothing {
    let nested_cfg = {
        "profile.agent.claude.nested.key": "val"
        "profile.agent.claude.id": "claude"
    }
    let result = ($nested_cfg | cfg extract nested "profile.agent" "claude" --output-separator "_")
    assert equal $result.nested_key "val"
    assert equal $result.id "claude"
}

#
# init and setup with --root-path
#

@test
def "init with root-path loads config and builds index" [] {
    let tmp = (mktemp --directory)
    try {
        let conf_dir = ($tmp | path join "conf")
        mkdir $conf_dir
        "[chat]\nbase_path = \"/tmp/chat\"\n" | save --force ($conf_dir | path join "config.toml")

        with-env {XDG_CONFIG_HOME: ($tmp | path join "xdg")} {
            cfg init "testcfgapp" --root-path $tmp
            assert equal $env.testcfgapp.cfg.chat.base_path "/tmp/chat"
            assert equal ($env.testcfgapp.cfg_idx | get "chat.base_path") "/tmp/chat"
            assert equal $env.testcfgapp.cfg.root_path $tmp
        }
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

@test
def "init with root-path errors on invalid toml" [] {
    let tmp = (mktemp --directory)
    try {
        let conf_dir = ($tmp | path join "conf")
        mkdir $conf_dir
        "not = [valid toml" | save --force ($conf_dir | path join "config.toml")

        with-env {XDG_CONFIG_HOME: ($tmp | path join "xdg")} {
            assert error { cfg init "testcfgbad" --root-path $tmp }
        }
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

@test
def "setup with root-path copies skeleton config into XDG_CONFIG_HOME" [] {
    let tmp = (mktemp --directory)
    try {
        let conf_dir = ($tmp | path join "conf")
        let xdg_dir = ($tmp | path join "xdg")
        mkdir $conf_dir
        "[app]\nname = \"demo\"\n" | save --force ($conf_dir | path join "config.skel.toml")

        let result = (
            with-env {XDG_CONFIG_HOME: $xdg_dir} {
                cfg setup "testsetupapp" --root-path $tmp
            }
        )
        assert equal $result.created true
        assert ($result.path | path exists)
        assert equal (open --raw $result.path) "[app]\nname = \"demo\"\n"
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}
