const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use version

# ls-remote output of a monorepo, sorted newest first by git
@before-each
def setup [] {
    {
        lines: [
            "943dc005f792d401b0dd24dd965082bdcb3a5f09\trefs/tags/vscode-v1.0.0"
            "a6b15d33daf6ab7d35569f6d711fdb630b9f04e7\trefs/tags/v2.3.0"
            "a6b15d33daf6ab7d35569f6d711fdb630b9f04e8\trefs/tags/v2.3.0^{}"
            "fedc6f208aa2bd54c1019227214568083f6380ad\trefs/tags/v2.2.7"
            "0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f\trefs/tags/v1.19.5"
        ]
    }
}

@test
def "select-latest-tag returns first tag without pattern" [] {
    let context = $in
    assert equal ($context.lines | version select-latest-tag) "vscode-v1.0.0"
}

@test
def "select-latest-tag applies tag pattern" [] {
    let context = $in
    assert equal ($context.lines | version select-latest-tag '^v2\.\d+\.\d+$') "2.3.0"
}

@test
def "select-latest-tag skips peeled tag refs" [] {
    let context = $in
    let lines = ($context.lines | skip 1)
    assert equal ($lines | version select-latest-tag '^v2\.3\.0') "2.3.0"
}

@test
def "select-latest-tag returns empty string without match" [] {
    let context = $in
    assert equal ($context.lines | version select-latest-tag '^v9\.') ""
}

@test
def "select-latest-tag returns empty string for empty input" [] {
    assert equal ([] | version select-latest-tag) ""
}
