use std/log

# Podman Kube Template Renderer
#
# Renders Jinja2 Podman Kubernetes YAML templates using minijinja-cli.

# Render a Jinja2 YAML template to a file using minijinja-cli
export def "render template" [
    template_path: path  # Path to the Jinja2 template file
    data: record         # Data record passed to the template
    output_path: path    # Output file path for the rendered YAML
] {
    log debug $"Rendering template: ($template_path)"
    log debug $"Output path: ($output_path)"

    # Get template directory for includes
    let template_dir = ($template_path | path dirname)

    # Ensure output directory exists
    let output_dir = ($output_path | path dirname)
    if not ($output_dir | path exists) {
        mkdir $output_dir
    }

    # Save data to temp TOML file (cleaner string representation).
    # The name is derived from the output file so that concurrent renders into
    # the same directory (one YAML per agent, plus the shared pod) do not
    # overwrite each other's data before minijinja-cli reads it.
    let output_stem = ($output_path | path basename | str replace --regex '\.[^.]*$' '')
    let temp_data_path = ($output_dir | path join $"($output_stem)-data.toml")
    $data | to toml | save --force $temp_data_path

    # Render template with minijinja-cli
    let result = (
        ^minijinja-cli --safe-path $template_dir --format toml --autoescape=none --output $output_path $template_path $temp_data_path
        | complete
    )

    rm --force $temp_data_path

    if $result.exit_code != 0 {
        error make {
            msg: $"Failed to render template ($template_path): ($result.stderr | str trim)"
        }
    }

    log debug $"Template rendered to: ($output_path)"
    $output_path
}
