const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use podman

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
        "if [ \"$1\" = \"build\" ] && [ -n \"$FAKE_BUILD_CAPTURE_DIR\" ]; then"
        "    mkdir -p \"$FAKE_BUILD_CAPTURE_DIR\""
        "    prev=\"\""
        "    for arg in \"$@\"; do"
        "        if [ \"$prev\" = \"-f\" ]; then"
        "            cp \"$arg\" \"$FAKE_BUILD_CAPTURE_DIR/Containerfile\""
        "        fi"
        "        if [ \"$prev\" = \"--authfile\" ]; then"
        "            cp \"$arg\" \"$FAKE_BUILD_CAPTURE_DIR/auth.json\""
        "        fi"
        "        prev=\"$arg\""
        "    done"
        "fi"
        "if [ \"$1\" = \"network\" ] && [ \"$2\" = \"exists\" ] && [ -n \"$FAKE_NETWORK_EXISTS\" ]; then"
        "    if [ \"$FAKE_NETWORK_EXISTS\" = \"true\" ]; then"
        "        exit 0"
        "    fi"
        "    exit 1"
        "fi"
        "if [ -n \"$FAKE_STDOUT_FILE\" ]; then"
        "    cat \"$FAKE_STDOUT_FILE\""
        "elif [ -n \"$FAKE_STDOUT\" ]; then"
        "    printf '%s' \"$FAKE_STDOUT\""
        "fi"
        "if [ -n \"$FAKE_STDERR\" ]; then"
        "    printf '%s\\n' \"$FAKE_STDERR\" >&2"
        "fi"
        "exit \"${FAKE_EXIT_CODE:-0}\""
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

#
# 1. version
#

@test
def "version strips podman prefix, trims output, and errors on non-zero exit" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_STDOUT: "podman version 5.4.1  \n"
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman version) "5.4.1"
        }

        assert equal (read-podman-calls $log_file) [["--version"]]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "podman not available"
            FAKE_EXIT_CODE: "127"
        } {
            assert error { podman version }
        }
    }
}

#
# 2. network exists / create / remove / ensure
#

@test
def "network exists maps exit codes 0 and 1 to booleans and throws on other codes" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman network exists "test-net") true
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "1"
        } {
            assert equal (podman network exists "test-net") false
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_STDERR: "permission denied"
            FAKE_EXIT_CODE: "2"
        } {
            assert error { podman network exists "test-net" }
        }

        assert equal (read-podman-calls $log_file) [
            ["network" "exists" "test-net"]
            ["network" "exists" "test-net"]
            ["network" "exists" "test-net"]
        ]
    }
}

@test
def "network create passes bridge driver and propagates errors" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "0"
        } {
            podman network create "test-net"
        }

        assert equal (read-podman-calls $log_file) [
            ["network" "create" "--driver" "bridge" "test-net"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "create failed"
            FAKE_EXIT_CODE: "125"
        } {
            assert error { podman network create "test-net" }
        }
    }
}

@test
def "network remove enforces ignore-missing contract" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman network remove "test-net") true
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "Error: network test-net not found"
            FAKE_EXIT_CODE: "1"
        } {
            assert equal (podman network remove "test-net" --ignore-missing) false
            assert error { podman network remove "test-net" }
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "Error: no such network: test-net"
            FAKE_EXIT_CODE: "1"
        } {
            assert equal (podman network remove "test-net" --ignore-missing) false
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "Error: network has active endpoints"
            FAKE_EXIT_CODE: "1"
        } {
            assert error { podman network remove "test-net" --ignore-missing }
        }
    }
}

@test
def "network ensure creates network only when absent" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_existing = ($tmp | path join "existing.log")
        let log_missing = ($tmp | path join "missing.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_existing
            FAKE_NETWORK_EXISTS: "true"
        } {
            podman network ensure "test-net"
        }

        assert equal (read-podman-calls $log_existing) [
            ["network" "exists" "test-net"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_missing
            FAKE_NETWORK_EXISTS: "false"
        } {
            podman network ensure "test-net"
        }

        assert equal (read-podman-calls $log_missing) [
            ["network" "exists" "test-net"]
            ["network" "create" "--driver" "bridge" "test-net"]
        ]
    }
}

#
# 3. pod exists / state / start / stop / rm / ps
#

@test
def "pod exists maps exit codes 0 and 1 to booleans and throws on other codes" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman pod exists "testpod-agent") true
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "1"
        } {
            assert equal (podman pod exists "testpod-agent") false
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_STDERR: "storage error"
            FAKE_EXIT_CODE: "2"
        } {
            assert error { podman pod exists "testpod-agent" }
        }

        assert equal (read-podman-calls $log_file) [
            ["pod" "exists" "testpod-agent"]
            ["pod" "exists" "testpod-agent"]
            ["pod" "exists" "testpod-agent"]
        ]
    }
}

@test
def "pod state inspects pod format and trims output" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_STDOUT: "Running\n"
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman pod state "testpod-agent") "Running"
        }

        assert equal (read-podman-calls $log_file) [
            ["pod" "inspect" "testpod-agent" "--format" "{{.State}}"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "no such pod"
            FAKE_EXIT_CODE: "125"
        } {
            assert error { podman pod state "testpod-agent" }
        }
    }
}

@test
def "pod start, stop, and rm pass expected argv and throw on failure" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "0"
        } {
            podman pod start "testpod-agent"
            podman pod stop "testpod-agent"
            podman pod rm "testpod-agent"
        }

        assert equal (read-podman-calls $log_file) [
            ["pod" "start" "testpod-agent"]
            ["pod" "stop" "testpod-agent"]
            ["pod" "rm" "testpod-agent"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "pod failure"
            FAKE_EXIT_CODE: "125"
        } {
            assert error { podman pod start "testpod-agent" }
            assert error { podman pod stop "testpod-agent" }
            assert error { podman pod rm "testpod-agent" }
        }
    }
}

@test
def "pod ps parses json with optional prefix and handles empty responses" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let json_file = ($tmp | path join "pods.json")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        let sample_json = ([
            {
                Id: "1234567890abcdef1234"
                Name: "testpod-claude"
                Status: "Running"
                Created: "2026-12-19T10:00:00Z"
                Containers: [{Id: "c1"} {Id: "c2"}]
            }
            {
                Id: "fedcba09876543210000"
                Name: "testpod-shared"
                Status: "Exited"
                Created: "2026-12-18T08:30:00Z"
                Containers: null
            }
        ] | to json)
        $sample_json | save --force $json_file

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_STDOUT_FILE: $json_file
            FAKE_EXIT_CODE: "0"
        } {
            let pods = (podman pod ps)
            assert equal $pods [
                {
                    id: "1234567890ab"
                    name: "testpod-claude"
                    status: "Running"
                    created: ("2026-12-19T10:00:00Z" | into datetime)
                    containers: 2
                }
                {
                    id: "fedcba098765"
                    name: "testpod-shared"
                    status: "Exited"
                    created: ("2026-12-18T08:30:00Z" | into datetime)
                    containers: 0
                }
            ]

            let filtered = (podman pod ps --prefix "testpod")
            assert equal ($filtered | length) 2
        }

        assert equal (read-podman-calls $log_file) [
            ["pod" "ls" "--format" "json"]
            ["pod" "ls" "--format" "json" "--filter" "name=testpod-"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDOUT: "[]"
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman pod ps) []
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDOUT: "null"
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman pod ps) []
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDOUT: ""
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman pod ps) []
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "list failed"
            FAKE_EXIT_CODE: "125"
        } {
            assert error { podman pod ps }
        }
    }
}

#
# 4. container ps / stop / restart
#

@test
def "container ps parses json rows and handles empty responses" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let json_file = ($tmp | path join "containers.json")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        let sample_json = ([
            {
                Id: "abcdef1234567890"
                Names: ["c1" "c1-alias"]
                Image: "localhost/claude:latest"
                State: "running"
                Status: "Up 2 minutes"
                PodName: "testpod-claude"
            }
            {
                Id: "0011223344556677"
                Names: ["standalone"]
                Image: "localhost/tool:latest"
                State: "exited"
                Status: "Exited (0)"
            }
        ] | to json)
        $sample_json | save --force $json_file

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_STDOUT_FILE: $json_file
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman container ps) [
                {
                    id: "abcdef123456"
                    name: "c1, c1-alias"
                    image: "localhost/claude:latest"
                    state: "running"
                    status: "Up 2 minutes"
                    pod: "testpod-claude"
                }
                {
                    id: "001122334455"
                    name: "standalone"
                    image: "localhost/tool:latest"
                    state: "exited"
                    status: "Exited (0)"
                    pod: ""
                }
            ]
        }

        assert equal (read-podman-calls $log_file) [
            ["ps" "--format" "json"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDOUT: "[]"
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman container ps) []
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDOUT: "null"
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman container ps) []
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDOUT: ""
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman container ps) []
        }
    }
}

@test
def "container stop and restart pass expected argv and throw on failure" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "0"
        } {
            podman container stop "test-container"
            podman container restart "test-container"
        }

        assert equal (read-podman-calls $log_file) [
            ["stop" "test-container"]
            ["restart" "test-container"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "container error"
            FAKE_EXIT_CODE: "125"
        } {
            assert error { podman container stop "test-container" }
            assert error { podman container restart "test-container" }
        }
    }
}

#
# 5. kube play
#

@test
def "kube play handles optional network and replace flags and throws on failure" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let yaml_path = ($tmp | path join "pod.yaml")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "0"
        } {
            podman kube play $yaml_path
            podman kube play $yaml_path --network "test-net"
            podman kube play $yaml_path --network "test-net" --replace
        }

        assert equal (read-podman-calls $log_file) [
            ["kube" "play" $yaml_path]
            ["kube" "play" "--network" "test-net" $yaml_path]
            ["kube" "play" "--replace" "--network" "test-net" $yaml_path]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "invalid manifest"
            FAKE_EXIT_CODE: "125"
        } {
            assert error { podman kube play $yaml_path --replace }
        }
    }
}

#
# 6. exec
#

@test
def "exec captured mode returns stdout, preserves spread flags, and throws on failure" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        let cmd = ["node" "--enable-source-maps" "dist/index.js" "list"]
        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_STDOUT: "ok-output\n"
            FAKE_EXIT_CODE: "0"
        } {
            let out = (podman exec "my-container" --workdir "/app" ...$cmd)
            assert equal $out "ok-output\n"
        }

        assert equal (read-podman-calls $log_file) [
            ["exec" "--workdir" "/app" "my-container" "node" "--enable-source-maps" "dist/index.js" "list"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "exec failed"
            FAKE_EXIT_CODE: "1"
        } {
            assert error { podman exec "my-container" ...$cmd }
        }
    }
}

@test
def "exec stream and interactive modes return null, pass expected flags, and propagate errors" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        let cmd = ["node" "--enable-source-maps" "dist/index.js"]
        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "0"
        } {
            let stream_out = (podman exec "my-container" --workdir "/app" --stream ...$cmd)
            let tty_out = (podman exec "my-container" --interactive "/usr/local/bin/start.nu")
            assert equal $stream_out null
            assert equal $tty_out null
        }

        assert equal (read-podman-calls $log_file) [
            ["exec" "--workdir" "/app" "my-container" "node" "--enable-source-maps" "dist/index.js"]
            ["exec" "--tty" "--interactive" "my-container" "/usr/local/bin/start.nu"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_EXIT_CODE: "42"
        } {
            assert error { podman exec "my-container" --stream "true" }
            assert error { podman exec "my-container" --interactive "/usr/local/bin/start.nu" }
        }
    }
}

@test
def "exec rejects conflicting flags and empty command before calling podman" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
        } {
            assert error { podman exec "my-container" --stream --interactive "sh" }
            assert error { podman exec "my-container" }
        }

        assert equal (read-podman-calls $log_file | length) 0
    }
}

#
# 7. image build
#

@test
def "image build validates inputs before calling podman" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let missing_cf = ($tmp | path join "Containerfile")
        let valid_cf = ($tmp | path join "ValidContainerfile")
        let missing_ctx = ($tmp | path join "missing-context")
        mkdir $stub_dir
        create-podman-stub $stub_dir
        "# comment only\nRUN echo hi\n" | save --force $valid_cf

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
        } {
            assert error { podman image build "localhost/test:latest" $missing_cf $tmp }
            assert error { podman image build "localhost/test:latest" $valid_cf $missing_ctx }
            assert error {
                podman image build "localhost/test:latest" $valid_cf $tmp --base-image-override "debian:bookworm-slim"
            }
        }

        assert equal (read-podman-calls $log_file | length) 0
    }
}

@test
def "image build overrides first FROM, passes flags, and cleans temp dir on success and failure" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_ok = ($tmp | path join "build-ok.log")
        let log_fail = ($tmp | path join "build-fail.log")
        let capture_dir = ($tmp | path join "captured")
        let cf = ($tmp | path join "Containerfile")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        "# leading comment\nARG FOO=bar\nFROM alpine:3.19\nFROM alpine:3.19 AS final\nRUN echo hi\n"
        | save --force $cf

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_ok
            FAKE_BUILD_CAPTURE_DIR: $capture_dir
            FAKE_EXIT_CODE: "0"
        } {
            (
                podman image build
                    "localhost/test:latest"
                    $cf
                    $tmp
                    --base-image-override "debian:bookworm-slim"
                    --build-args {TZ: "UTC", VERSION: "1.2.3"}
                    --no-cache
            )
        }

        let captured_cf = (open --raw ($capture_dir | path join "Containerfile"))
        assert ($captured_cf | str contains "# leading comment")
        assert ($captured_cf | str contains "ARG FOO=bar")
        assert ($captured_cf | str contains "FROM debian:bookworm-slim")
        assert ($captured_cf | str contains "FROM alpine:3.19 AS final")

        let captured_auth = (open --raw ($capture_dir | path join "auth.json") | from json)
        assert equal $captured_auth {auths: {}}

        let ok_call = (read-podman-calls $log_ok | first)
        let auth_idx = ($ok_call | enumerate | where item == "--authfile" | first | get index)
        let auth_path = ($ok_call | get ($auth_idx + 1))
        let temp_dir_ok = ($auth_path | path dirname)
        assert (not ($temp_dir_ok | path exists))
        assert ("--no-cache" in $ok_call)
        assert ("--pull=newer" in $ok_call)
        assert ("TZ=UTC" in $ok_call)
        assert ("VERSION=1.2.3" in $ok_call)
        assert ("-t" in $ok_call)
        assert ("localhost/test:latest" in $ok_call)
        assert (($ok_call | last) == ($tmp | path expand))

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_fail
            FAKE_STDERR: "build exploded"
            FAKE_EXIT_CODE: "1"
        } {
            assert error { podman image build "localhost/test:latest" $cf $tmp }
        }

        let fail_call = (read-podman-calls $log_fail | first)
        let fail_auth_idx = ($fail_call | enumerate | where item == "--authfile" | first | get index)
        let fail_temp_dir = (($fail_call | get ($fail_auth_idx + 1)) | path dirname)
        assert (not ($fail_temp_dir | path exists))
    }
}

#
# 8. image list
#

@test
def "image list parses tsv into typed table and handles empty output" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        let tsv_file = ($tmp | path join "images.tsv")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        [
            "localhost/claude\tlatest\tabc123def456\t1.23 GB\t2 weeks ago\tfalse"
            "localhost/claude\t<none>\tdeadbeef1234\t500 MB\t3 days ago\ttrue"
        ]
        | str join "\n"
        | save --force $tsv_file

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_STDOUT_FILE: $tsv_file
            FAKE_EXIT_CODE: "0"
        } {
            let images = (podman image list)
            assert equal $images [
                {
                    repo: "localhost/claude"
                    tag: "latest"
                    image_tag: "localhost/claude:latest"
                    id: "abc123def456"
                    size: 1230000000b
                    created: "2 weeks ago"
                    dangling: false
                }
                {
                    repo: "localhost/claude"
                    tag: "<none>"
                    image_tag: "localhost/claude:<none>"
                    id: "deadbeef1234"
                    size: 500000000b
                    created: "3 days ago"
                    dangling: true
                }
            ]
        }

        let first_call = (read-podman-calls $log_file | first)
        assert equal ($first_call | take 2) ["images" "--format"]
        assert equal ($first_call | skip 2 | str join "\t") "{{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.Size}}\t{{.CreatedSince}}\t{{.Dangling}}"

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDOUT: ""
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman image list) []
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "images failed"
            FAKE_EXIT_CODE: "125"
        } {
            assert error { podman image list }
        }
    }
}

#
# 9. image remove
#

@test
def "image remove passes force flag and enforces ignore-missing contract" [] {
    with-temp-dir {|tmp|
        let stub_dir = ($tmp | path join "bin")
        let log_file = ($tmp | path join "podman.log")
        mkdir $stub_dir
        create-podman-stub $stub_dir

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_PODMAN_LOG: $log_file
            FAKE_EXIT_CODE: "0"
        } {
            assert equal (podman image remove "localhost/test:latest") true
            assert equal (podman image remove "localhost/test:latest" --force) true
        }

        assert equal (read-podman-calls $log_file) [
            ["rmi" "localhost/test:latest"]
            ["rmi" "--force" "localhost/test:latest"]
        ]

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "Error: localhost/test:latest: image not known"
            FAKE_EXIT_CODE: "1"
        } {
            assert equal (podman image remove "localhost/test:latest" --ignore-missing) false
            assert error { podman image remove "localhost/test:latest" }
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "Error: no such image"
            FAKE_EXIT_CODE: "1"
        } {
            assert equal (podman image remove "localhost/test:latest" --ignore-missing) false
        }

        with-env {
            PATH: ($env.PATH | prepend $stub_dir)
            FAKE_STDERR: "Error: image is in use by a container"
            FAKE_EXIT_CODE: "2"
        } {
            assert error { podman image remove "localhost/test:latest" --ignore-missing }
        }
    }
}
