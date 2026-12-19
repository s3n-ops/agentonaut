const NU_LIB_DIRS = [(path self "../mod")]

use std/assert
use std/testing *

use profile

@before-each
def setup [] {
    {
        profiles: {
            container: {
                antigravity: {description: "Antigravity container"}
                claude: {description: "Claude container"}
            }
            mcp: {
                nushell: {description: "Nushell MCP"}
            }
        }
        flat_profiles: [
            {id: "antigravity" type: "container" description: "Antigravity container"}
            {id: "claude" type: "container" description: "Claude container"}
            {id: "nushell" type: "mcp" description: "Nushell MCP"}
        ]
    }
}

@test
def "list-by-type returns profiles of given type" []: record -> nothing {
    let result = ($in.profiles | profile list-by-type "mcp")
    assert equal ($result | length) 1
    assert equal ($result | first | get id) "nushell"
    assert equal ($result | first | get type) "mcp"
}

@test
def "list-by-type returns empty list for unknown type" []: record -> nothing {
    assert equal ($in.profiles | profile list-by-type "nonexistent") []
}

@test
def "get-nested finds profile by type and name" []: record -> nothing {
    let result = ($in.profiles | profile get-nested "container" "antigravity")
    assert equal $result.id "antigravity"
    assert equal $result.type "container"
}

@test
def "get-nested errors on missing profile name" []: record -> nothing {
    let ctx = $in
    assert error { $ctx.profiles | profile get-nested "container" "nonexistent" }
}

@test
def "get-nested errors on missing profile type" []: record -> nothing {
    let ctx = $in
    assert error { $ctx.profiles | profile get-nested "nonexistent" "antigravity" }
}

#
# query
#

@test
def "query returns profiles matching field value" []: record -> nothing {
    let result = (profile query "type" "container" $in.flat_profiles)
    assert equal ($result | length) 2
}

@test
def "query returns empty list when no match" []: record -> nothing {
    assert equal (profile query "type" "nonexistent" $in.flat_profiles) []
}
