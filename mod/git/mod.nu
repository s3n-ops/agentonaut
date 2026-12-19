use std/log
const GIT_MODULE_VERSION = "0.2.8"

# Execute a git command and throw an error on non-zero exit status
def run-git [
    args: list<string>
    context: string
]: nothing -> nothing {
    let result = (^git ...$args | complete)
    if $result.exit_code != 0 {
        error make {msg: $"($context): ($result.stderr | str trim)"}
    }
}

# Extract the repository subdirectory from a containerfile path
export def "repo-dir" [containerfile: string]: nothing -> string {
    if $containerfile =~ "/" {
        $containerfile | path dirname
    } else {
        "."
    }
}

# Download a GitHub directory using git sparse checkout
export def "download dir" [
    repo_url: string    # Repository URL (e.g., "https://github.com/anthropics/claude-code")
    repo_dir: string    # Relative path to the target directory in the repository (e.g., ".devcontainer")
    repo_branch: string # Branch to checkout (e.g., "main")
    target_dir: string  # Local directory to save files (e.g., "./container/contrib")
]: any -> nothing {
    log info $"Downloading ($repo_dir) from ($repo_url) - branch: ($repo_branch)..."

    let target_path = ($target_dir | path expand)
    mkdir $target_path

    # Check if Git repository already exists
    let git_dir = ($target_path | path join ".git")

    if ($git_dir | path exists) {
        log info "Repository already exists, updating..."
        run-git ["-C" $target_path "fetch" "--depth=1" "origin" $repo_branch] $"Failed to update ($target_dir)"
        run-git ["-C" $target_path "reset" "--hard" "FETCH_HEAD"] $"Failed to reset ($target_dir)"
        log info $"Download complete: ($target_dir)"
    } else {
        log info "Initializing sparse checkout..."
        run-git ["-C" $target_path "init"] $"Failed to initialize git repository in ($target_dir)"
        run-git ["-C" $target_path "remote" "add" "origin" $repo_url] $"Failed to add remote ($repo_url)"
        run-git ["-C" $target_path "config" "core.sparseCheckout" "true"] $"Failed to enable sparse checkout in ($target_dir)"

        # Configure sparse checkout to only get the specified directory
        let checkout_path = if ($repo_dir == ".") {
            "*"
        } else {
            $"($repo_dir)/*"
        }
        $checkout_path | save --force ($target_path | path join ".git/info/sparse-checkout")

        # Pull only the specified directory with minimal history
        log info "Fetching files from repository..."
        run-git ["-C" $target_path "pull" "--depth=1" "origin" $repo_branch] $"Failed to download ($target_dir)"
        log info $"Download complete: ($target_dir)"
    }
}

# Download complete repository (full clone, not sparse)
export def "clone repo" [
    repo_url: string    # Repository URL
    target_dir: string  # Local directory to save repository
    --branch: string = "main"  # Branch to checkout
    --depth: int        # Optional depth for shallow clone
]: any -> nothing {
    log info $"Cloning repository from ($repo_url) - branch: ($branch)..."

    let target_path = ($target_dir | path expand)
    let git_dir = ($target_path | path join ".git")

    if ($git_dir | path exists) {
        log info "Repository already exists, updating..."

        run-git ["-C" $target_path "fetch" "origin" $branch] $"Failed to update ($target_dir)"
        run-git ["-C" $target_path "reset" "--hard" $"origin/($branch)"] $"Failed to reset ($target_dir)"
        log info $"Update complete: ($target_dir)"
    } else {
        log info "Cloning repository..."
        mkdir $target_path

        let clone_args = if ($depth != null) {
            [
                "clone"
                "--branch"
                $branch
                "--depth"
                ($depth | into string)
                $repo_url
                $target_path
            ]
        } else {
            ["clone" "--branch" $branch $repo_url $target_path]
        }

        run-git $clone_args $"Failed to clone ($repo_url)"
        log info $"Clone complete: ($target_dir)"
    }
}

# Download all upstream profiles from provided config array
export def "download all" [...profiles: list<any>]: any -> any {
    log info "Downloading all upstream container profiles..."

    let upstream_profiles = ($profiles | where origin == "upstream")

    if ($upstream_profiles | is-empty) {
        log warning "No upstream profiles found in config"
        return
    }

    let count = ($upstream_profiles | length)
    log info $"Found ($count) upstream profiles to download"

    $upstream_profiles | each {|profile|
        log info $"Downloading profile: ($profile.id)"

        let repo_url = $profile.repo
        let local_dir = $profile.local_dir
        let containerfile = $profile.containerfile

        # Extract directory from containerfile path (e.g., ".devcontainer/Dockerfile" → ".devcontainer")
        let repo_dir = (repo-dir $containerfile)

        let repo_branch = $profile.repo_branch? | default "main"

        download dir $repo_url $repo_dir $repo_branch $local_dir
    }

    log info "All upstream profiles downloaded"
}

