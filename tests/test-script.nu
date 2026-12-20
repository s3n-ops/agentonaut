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
