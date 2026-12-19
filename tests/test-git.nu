const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use git

@test
def "repo-dir extracts parent directory from containerfile path" [] {
    assert equal (git repo-dir ".devcontainer/Dockerfile") ".devcontainer"
}

@test
def "repo-dir returns dot when containerfile is at root" [] {
    assert equal (git repo-dir "Dockerfile") "."
}

@test
def "clone repo clones local repository" [] {
    let tmp = (mktemp --directory)
    try {
        let src_dir = ($tmp | path join "src")
        let dst_dir = ($tmp | path join "dst")
        mkdir $src_dir

        ^git -C $src_dir init --initial-branch=main | ignore
        ^git -C $src_dir config user.name "Test User"
        ^git -C $src_dir config user.email "test@example.com"
        "hello\n" | save --force ($src_dir | path join "README.md")
        ^git -C $src_dir add README.md
        ^git -C $src_dir commit --quiet -m "Initial commit"

        git clone repo $src_dir $dst_dir --branch "main"
        assert (($dst_dir | path join "README.md") | path exists)
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}

@test
def "clone repo errors when source repository does not exist" [] {
    let tmp = (mktemp --directory)
    try {
        let missing_src = ($tmp | path join "does-not-exist")
        let dst_dir = ($tmp | path join "dst")
        assert error { git clone repo $missing_src $dst_dir --branch "main" }
    } catch {|err|
        rm --recursive --force $tmp
        error make $err
    }
    rm --recursive --force $tmp
}
