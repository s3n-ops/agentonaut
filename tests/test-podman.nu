const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use podman

def create-podman-stub [stub_dir: path] {
    let stub_path = ($stub_dir | path join "podman")
    [
        "#!/bin/sh"
        "if [ \"$FAKE_PODMAN_MODE\" = \"fail\" ]; then"
        "    echo \"podman failure\" >&2"
        "    exit 125"
        "fi"
        "if [ \"$1\" = \"pod\" ] && [ \"$2\" = \"ls\" ]; then"
        "    for arg in \"$@\"; do"
        "        if [ \"$arg\" = \"json\" ]; then"
        "            echo '[{\"Name\":\"agentonaut-claude\"}]'"
        "            exit 0"
        "        fi"
        "    done"
        "    echo \"POD_ID agentonaut-claude Running\""
        "    exit 0"
        "fi"
        "exit 0"
    ]
    | str join "\n"
    | save --force $stub_path
    chmod +x $stub_path
}

@test
def "build containerfile errors when Containerfile is missing" [] {
    let tmp = (mktemp --directory)
    try {
        let missing = ($tmp | path join "Containerfile")
        assert error { podman build containerfile "localhost/test:latest" $missing $tmp $tmp }
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

@test
def "build containerfile errors when context directory is missing" [] {
    let tmp = (mktemp --directory)
    try {
        let cf = ($tmp | path join "Containerfile")
        "FROM alpine:3.19\n" | save --force $cf
        let missing_ctx = ($tmp | path join "missing-context")
        assert error { podman build containerfile "localhost/test:latest" $cf $missing_ctx $tmp }
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

@test
def "build containerfile errors when base-image-override finds no FROM line" [] {
    let tmp = (mktemp --directory)
    try {
        let cf = ($tmp | path join "Containerfile")
        "# comment only\nRUN echo hi\n" | save --force $cf
        assert error {
            podman build containerfile "localhost/test:latest" $cf $tmp $tmp --base-image-override "debian:bookworm-slim"
        }
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

@test
def "build containerfile replaces FROM after leading comments and ARG" [] {
    let tmp = (mktemp --directory)
    try {
        let stub_dir = ($tmp | path join "bin")
        let root_dir = ($tmp | path join "root")
        let cf = ($tmp | path join "Containerfile")
        mkdir $stub_dir
        mkdir $root_dir
        create-podman-stub $stub_dir

        "# leading comment\nARG FOO=bar\nFROM alpine:3.19\nRUN echo hi\n" | save --force $cf

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_MODE: "ok"
        } {
            podman build containerfile "localhost/test:latest" $cf $tmp $root_dir --base-image-override "debian:bookworm-slim"
        }

        let overridden = ($root_dir | path join ".build" "Containerfile.localhost_test_latest")
        assert ($overridden | path exists)
        let content = (open --raw $overridden)
        assert ($content | str contains "# leading comment")
        assert ($content | str contains "ARG FOO=bar")
        assert ($content | str contains "FROM debian:bookworm-slim")
        assert (not ($content | str contains "FROM alpine:3.19"))
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

@test
def "pod commands succeed when podman exits zero" [] {
    let tmp = (mktemp --directory)
    try {
        let stub_dir = ($tmp | path join "bin")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_MODE: "ok"
        } {
            assert equal (podman pod exists "agentonaut-claude") true
            assert equal (podman pod exists "agentonaut-missing") false
            assert equal (podman pod ps | str trim) "POD_ID agentonaut-claude Running"
            podman pod stop "agentonaut-claude"
            podman pod rm "agentonaut-claude"
        }
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

@test
def "pod commands throw error make when podman fails" [] {
    let tmp = (mktemp --directory)
    try {
        let stub_dir = ($tmp | path join "bin")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_MODE: "fail"
        } {
            assert error { podman pod exists "agentonaut-claude" }
            assert error { podman pod ps }
            assert error { podman pod stop "agentonaut-claude" }
            assert error { podman pod rm "agentonaut-claude" }
        }
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}
