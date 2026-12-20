const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use util

@test
def "sanitize name lowercases input" [] {
    assert equal ("MyApp" | util sanitize name) "myapp"
}

@test
def "sanitize name replaces hyphens and specials with underscore" [] {
    assert equal ("my-app!" | util sanitize name) "my_app_"
}

@test
def "sanitize name keeps alphanumeric and underscores unchanged" [] {
    assert equal ("valid_name123" | util sanitize name) "valid_name123"
}
