use std/assert
use std/testing *

def "test-cmd" [
    --add-workspace(-w): list<path> = []
] {
    $add_workspace
}

@test
def "list<path> accepts multiple absolute paths" [] {
    let result = (test-cmd --add-workspace ["/tmp" "/etc"])
    assert equal $result ["/tmp" "/etc"]
}

# Bare path literals expand tilde in list<path>; quoted strings stay literal.
@test
def "list<path> expands tilde in list elements" [] {
    let result = (test-cmd --add-workspace [~])
    assert equal $result [($nu.home-dir)]
}

@test
def "list<path> expands tilde with subpath" [] {
    let result = (test-cmd --add-workspace [~/.config])
    assert equal $result [($nu.home-dir | path join ".config")]
}

@test
def "list<path> handles multiple paths with tilde" [] {
    let result = (test-cmd --add-workspace [~/.config "/etc"])
    assert equal $result [($nu.home-dir | path join ".config") "/etc"]
}

@test
def "list<path> defaults to empty list" [] {
    let result = (test-cmd)
    assert equal $result []
}
