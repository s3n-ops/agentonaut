const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use script

# Stub commands for get namespaces tests.
# "tns" has two subcommands and no direct definition, so it qualifies as a namespace.
# "tns-leaf" is a direct leaf command and must not appear.
# "tns-single" has only one subcommand and must not appear.
def "main tns sub-a" [] {}
def "main tns sub-b" [] {}
def "main tns-leaf" [] {}
def "main tns-single sub-a" [] {}

@test
def "clean description returns first line only" [] {
    assert equal ("First line\nSecond line" | script clean description) "First line"
}

@test
def "clean description filters @example annotations" [] {
    assert equal ("Description\n@example foo { bar }" | script clean description) "Description"
}

@test
def "clean description filters Example: annotations" [] {
    assert equal ("Description\nExample: foo bar" | script clean description) "Description"
}

@test
def "clean description trims whitespace" [] {
    assert equal ("  trimmed  " | script clean description) "trimmed"
}

@test
def "clean description returns empty string for empty input" [] {
    assert equal ("" | script clean description) ""
}

@test
def "set-nested-path sets top-level key" [] {
    let result = (script set-nested-path {} ["key"] "value")
    assert equal $result.key "value"
}

@test
def "set-nested-path sets deeply nested key" [] {
    let result = (script set-nested-path {} ["a" "b" "c"] "deep")
    assert equal $result.a.b.c "deep"
}

@test
def "set-nested-path overwrites existing value" [] {
    let result = (script set-nested-path {a: {b: "old"}} ["a" "b"] "new")
    assert equal $result.a.b "new"
}

@test
def "set-nested-path preserves sibling keys" [] {
    let result = (script set-nested-path {a: {b: "keep" c: "also"}} ["a" "b"] "changed")
    assert equal $result.a.c "also"
}

@test
def "env override sets cfg and cfg_idx values while preserving siblings" [] {
    let result = (
        with-env {
            TESTAPP_SECTION_KEY: "injected"
            testapp: {
                cfg: {section: {key: "original" other: "keep"}}
                cfg_idx: {"section.key": "original" "section.other": "keep"}
            }
        } {
            script env override "testapp" "section.key"
            {
                cfg_val: $env.testapp.cfg.section.key
                cfg_sibling: $env.testapp.cfg.section.other
                idx_val: $env.testapp.cfg_idx."section.key"
                idx_sibling: $env.testapp.cfg_idx."section.other"
            }
        }
    )
    assert equal $result.cfg_val "injected"
    assert equal $result.cfg_sibling "keep"
    assert equal $result.idx_val "injected"
    assert equal $result.idx_sibling "keep"
}

@test
def "env override does nothing when env var is absent" [] {
    with-env {} {
        script env override "absent_app_xzqw" "section.key"
        assert (not ("absent_app_xzqw" in $env))
    }
}

@test
def "get namespaces returns namespace with two or more subcommands" [] {
    assert ("tns" in (script get namespaces))
}

@test
def "get namespaces excludes leaf commands" [] {
    assert (not ("tns-leaf" in (script get namespaces)))
}

@test
def "get namespaces excludes namespaces with fewer than two subcommands" [] {
    assert (not ("tns-single" in (script get namespaces)))
}
