# String and Path Utilities
const UTIL_MODULE_VERSION = "0.2.7"

# Sanitize app name to valid identifier (lowercase alphanumeric and underscores)
export def "sanitize name" []: any -> string {
    str lowercase
    | str replace --all --regex '[^a-z0-9_]' '_'
}

# Determine host timezone name (e.g., Europe/Berlin)
# Falls:
# 1. /etc/timezone exists, use its content
# 2. /etc/localtime is a symlink, extract from it
# 3. Default to UTC
export def "get-host-timezone" []: nothing -> string {
    if ("/etc/timezone" | path exists) {
        return (open --raw "/etc/timezone" | str trim)
    }

    # Extract from symlink (e.g., /etc/localtime -> /usr/share/zoneinfo/Europe/Berlin)
    let localtime = (ls -l /etc/localtime | get 0.target? | default "")
    if ($localtime | str contains "/zoneinfo/") {
        return ($localtime | str replace --regex '.*zoneinfo/' '')
    }

    "UTC"
}
