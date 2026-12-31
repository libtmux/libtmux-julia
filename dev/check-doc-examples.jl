using SHA

# The contextual mode starts tmux under this process's environment, so a client
# that names no socket would reach the developer's server without a sandbox.
include(joinpath(@__DIR__, "test-sandbox.jl"))
TestSandbox.enter_or_refuse!()

const DOC_EXAMPLE_ROOT = dirname(@__DIR__)

# A snippet that starts a server on its own socket, or a client that names none,
# leaves a socket in the sandbox. Fail with the names, never the values.
function check_sandbox_clean()
    try
        TestSandbox.verify!()
    catch error
        error isa TestSandbox.Refused || rethrow()
        println(
            stderr,
            "doc examples left sockets in the sandbox: ",
            sprint(showerror, error),
        )
        exit(1)
    end
    return nothing
end
const DOC_EXAMPLE_LANGUAGES =
    Set(("julia", "jl", "jldoctest", "@example", "@repl", "@eval", "@setup"))

function document_fences(text, path; languages=DOC_EXAMPLE_LANGUAGES)
    entries = NamedTuple[]
    lines = split(replace(text, "\r\n"=>"\n"), '\n'; keepempty=true)
    delimiter = nothing
    info = ""
    start = 0
    for (number, line) in enumerate(lines)
        if delimiter === nothing
            matched = match(r"^\s*(`{3,}|~{3,})([^`~]*)$", line)
            matched === nothing && continue
            delimiter, info = String.(matched.captures)
            info = strip(info)
            start = number
        elseif occursin(
            Regex(
                "^\\s*" * first(delimiter) * "{" * string(length(delimiter)) * ",}\\s*\$",
            ),
            line,
        )
            language = isempty(info) ? "" : first(split(info))
            if language in languages
                code = join(lines[(start+1):(number-1)], '\n') * "\n"
                push!(
                    entries,
                    (;
                        path,
                        ordinal=length(entries)+1,
                        line=start,
                        info,
                        language,
                        code,
                        fingerprint=bytes2hex(sha256(info * "\n" * code)),
                    ),
                )
            end
            delimiter = nothing
        end
    end
    delimiter === nothing || error("Unclosed fence at $path:$start")
    return entries
end

const DOC_SNIPPETS = Dict(
    ("README.md", 1) => (
        kind=:executable,
        gate=:context,
        fingerprint="ec9c3387f02563b029bf5b91d70b73d4a0eeef712218347867895746aaf4cfec",
        source="",
        note="Private server, captured screen and retained snapshot",
    ),
    ("README.md", 2) => (
        kind=:executable,
        gate=:context,
        fingerprint="e7f4bff7cba6384152ee7fd574a19181b2cad5d536822a7fd1f980b616720638",
        source="",
        note="Retained snapshot listed pane by pane",
    ),
    ("README.md", 3) => (
        kind=:executable,
        gate=:context,
        fingerprint="029e7d4dc79346d0fc7f92452ef6cc9ed701546e5fe20d8daaa200ba2535ca96",
        source="",
        note="Captured predicates without a live daemon",
    ),
    ("README.md", 4) => (
        kind=:executable,
        gate=:context,
        fingerprint="84dded560af8202985bc7eb1d5215588a8041d8fd8278394a345288539678b40",
        source="",
        note="A pane changed after it was read, read again through its reference",
    ),
    ("README.md", 5) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="1b740f15b2f14da824abb5342557f35ef0eeac27d394a5c9749d30af5fb5e338",
        source="",
        note="Server descriptions without contacting tmux",
    ),
    ("README.md", 6) => (
        kind=:executable,
        gate=:context,
        fingerprint="34e1d09ba6cd82fce91bbf2b79fed2d3dff1f73fe91e50cb233b71d82f65702f",
        source="",
        note="Panes split, resized, typed into and captured",
    ),
    ("README.md", 7) => (
        kind=:executable,
        gate=:context,
        fingerprint="feead0621ecb479829522f955d6b4eaeb915ee9c91d7b1ba7662ae7248eee750",
        source="",
        note="Typed text read back from a control output stream",
    ),
    ("README.md", 8) => (
        kind=:executable,
        gate=:context,
        fingerprint="3bc13cc4dd341884e55985bdbfa7b8b979a3d53fc0a6e0a70e67a0c963e3c0ae",
        source="",
        note="Screen wait after keys sent inside a watch block",
    ),
    ("README.md", 9) => (
        kind=:executable,
        gate=:context,
        fingerprint="e48ae00903a38bde2663d8e6117c0a0ade1aacefa63eaa29f4f8372882bc3407",
        source="",
        note="Several commands sent as one group",
    ),
    ("README.md", 10) => (
        kind=:executable,
        gate=:context,
        fingerprint="d849a32d6900a1647168b688cf6e8879ee4840c22c59428bb2b1cdd575cfd5f0",
        source="",
        note="Independent commands where one fails",
    ),
    ("README.md", 11) => (
        kind=:executable,
        gate=:context,
        fingerprint="1dbd141b976758284585323df9dd3ed05627170006f2daf4d8ce3b12267b1320",
        source="",
        note="Task-based captures and scoped control cleanup",
    ),
    ("README.md", 12) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="ac18abfbc26dc39ce9b7295bc9da9e1c2d03f6a69f41ccdc4eaaf2aa8a6ddaab",
        source="",
        note="Pure criterion encoding without a live daemon",
    ),
    ("README.md", 13) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="9c1dd133435a47a3e4e77817ee34650eb15cd36c410b064ed9d35acb84dda619",
        source="",
        note="JSON 1.9 criteria codec round trip",
    ),
    ("README.md", 14) => (
        kind=:executable,
        gate=:context,
        fingerprint="92a37440be5fd9547cfb6cd7f9b17f6854653454994504df69e486d7aad6e10a",
        source="",
        note="Retained snapshot projected through Tables 1.14",
    ),
    ("docs/criteria-wire.md", 1) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="5e39c218fce04c6abd60f8cadc6cf9744ae443167bbd2a961640b38c8a9c468d",
        source="",
        note="Pure criteria wire round trip",
    ),
    ("docs/criteria-wire.md", 2) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="fdfc97d8a85c504af4f6ac0dbd2f51375f2291a3b172717ca6bd54410049a56a",
        source="",
        note="JSON 1.9 criteria codec round trip",
    ),
    ("docs/projections.md", 1) => (
        kind=:executable,
        gate=:context,
        fingerprint="4d56cc0a335200ba2b1e277d4745342edc3aeae8edc64cc12d6b4757f0f07d5f",
        source="",
        note="Owned snapshot passed to pane_rows",
    ),
    ("docs/projections.md", 2) => (
        kind=:executable,
        gate=:context,
        fingerprint="b88c4bc32b35365f8f073940716b34bdeee28876ec6a1e5a1b2d64b0e31ddfd1",
        source="",
        note="Owned snapshot passed to pane_columns with Tables 1.14",
    ),
    ("docs/src/api-queries.md", 1) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="0b4638e747fa7615519dc0ce58fe752843ce25229d3379f4941e099b076533f3",
        source="",
        note="Pure native criterion composition and wire round trip",
    ),
    ("docs/src/index.md", 1) => (
        kind=:derived,
        gate=:external,
        fingerprint="cd8ae36ca441a4fc58c0251156380640005861762c32349331a13cc8b5a08872",
        source="examples/owned_capture.jl",
        note="",
    ),
    ("docs/src/observations.md", 1) => (
        kind=:derived,
        gate=:external,
        fingerprint="22027eab236347ca0ca20a9176c1848749fe344ef5191cfff38443480a5f4bc8",
        source="examples/output_stream.jl",
        note="",
    ),
    ("docs/src/observations.md", 2) => (
        kind=:executable,
        gate=:context,
        fingerprint="061520268653a4ed5d9570e1919066a9eccc693bb1ca9214bf11eef721ebdcb5",
        source="",
        note="Screen wait after keys sent inside a watch block",
    ),
    ("docs/src/observations.md", 3) => (
        kind=:derived,
        gate=:external,
        fingerprint="22efb45d99213798e2557d52f77160c2502adff1365e90acb57ec8d7e11b1985",
        source="examples/command_completion.jl",
        note="",
    ),
    ("docs/src/ownership.md", 1) => (
        kind=:derived,
        gate=:external,
        fingerprint="f12f354402c7599c75c906532ad9dbabf247dd1d62a25645202ecaaea535e142",
        source="examples/control_cancel.jl",
        note="",
    ),
    ("docs/src/queries.md", 1) => (
        kind=:derived,
        gate=:external,
        fingerprint="653f6f18181230c5bf0157924b0cea02566465c38d1d6185caaff8d25095c45e",
        source="examples/shared_windows.jl",
        note="",
    ),
    ("docs/src/queries.md", 2) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="d49a18ba90a5196cd097cfc4e8c72b50de4ee7b330988664f36a288776db8670",
        source="",
        note="Pure callable criteria and wire conversion",
    ),
    ("docs/src/workspaces.md", 1) => (
        kind=:derived,
        gate=:external,
        fingerprint="30416c46d48606ae135881798533f750bf53a945e194283b8509f3683b911d95",
        source="packages/LibTmuxWorkspace/examples/owned_load.jl",
        note="",
    ),
    ("packages/LibTmuxWorkspace/README.md", 1) => (
        kind=:executable,
        gate=:context,
        fingerprint="ab2ada071d0f64257c011afc715f8d5529aad6a1dfeeaaf3f96f0031226f8437",
        source="",
        note="Private server, workspace loaded and frozen",
    ),
    ("packages/LibTmuxWorkspace/README.md", 2) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="ca57abb7982931017f8f56d823101b8097adea66ba0e9c46653b1198f31c44cf",
        source="",
        note="Private copy of the shipped workspace configuration",
    ),
    ("packages/LibTmuxWorkspace/README.md", 3) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="9397cd954650794bea40b0bf5894992d29b0ba1b35be6c0fcbb104bd91d61455",
        source="",
        note="Workspace text parsed, expanded and planned without tmux",
    ),
    ("packages/LibTmuxWorkspace/README.md", 4) => (
        kind=:executable,
        gate=:context,
        fingerprint="3474dbfa248b047f7481d6c2e94c3d66cfad718843f2b62a422c4238d4a24f01",
        source="",
        note="Owned server and private workspace.yaml",
    ),
    ("packages/LibTmuxWorkspace/README.md", 5) => (
        kind=:executable,
        gate=:context,
        fingerprint="e15ec45c03b8ab1136be78b4e08be848428589fbae024fc9baa5d2f40052675b",
        source="",
        note="Second apply of the same plan fails with a retained result",
    ),
    ("packages/LibTmuxWorkspace/README.md", 6) => (
        kind=:executable,
        gate=:context,
        fingerprint="946a3b8973a07252ed28206f59dd482971fd8726b51041eb6a8f36ea37bb20c5",
        source="",
        note="Applied session frozen into a workspace document",
    ),
    ("packages/LibTmuxWorkspace/README.md", 7) => (
        kind=:executable,
        gate=:context,
        fingerprint="d3e17d2d572c86a8fb3f643053dfc3e930bd5023b4a8e0504448ec4e7d2ba1ac",
        source="",
        note="Private installation directory; installed launchers have a separate runtime gate",
    ),
    ("packages/LibTmuxWorkspace/README.md", 8) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="28035e8a9ce83a982032616d0de811035dfd3ac994ba3023bd5eb56b72c501d9",
        source="",
        note="Library entry point returns exit codes without a launcher",
    ),
    ("packages/LibTmuxWorkspace/README.md", 9) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="9b49987da0e512fcf508ac6ac0f57160b10c396776c3f1c422e299f2318af452",
        source="",
        note="Configuration error code and document path",
    ),
    ("packages/LibTmuxMCP/README.md", 1) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="45c11c15a0b1d89790bcc00981c2b6e7530fe02018d8e6bd28061eb029ef8e28",
        source="",
        note="Default tool catalog from an application, without tmux",
    ),
    ("packages/LibTmuxMCP/README.md", 2) => (
        kind=:executable,
        gate=:doctest,
        fingerprint="66b2c08c6d36b9ba115095cbd4490f1690ffc552cbff004d0c036bd77502700b",
        source="",
        note="Launcher entry point returns exit codes without tmux",
    ),
    ("src/screen_wait.jl", 1) => (
        kind=:illustrative,
        gate=:none,
        fingerprint="5ace613dc8942086cceab8005876d96bb5737f2f4f6bab279598a25be696a8b2",
        source="",
        note="Screen wait after keys sent inside a watch block",
    ),
    ("src/operations.jl", 1) => (
        kind=:executable,
        gate=:context,
        fingerprint="68b80e665c80aed40c492faf47a906ae7dfd10138d822fcd55560c2c02101410",
        source="",
        note="Borrowed endpoint ended on request, then the owner closes",
    ),
    ("src/formats.jl", 1) => (
        kind=:executable,
        gate=:context,
        fingerprint="bc1e99dde60cc5f77405df4dd482b2ad03a6a8a44cc9dc7446cd051f4ea705b6",
        source="",
        note="Owned server and exact pane reference",
    ),
    ("src/program.jl", 1) => (
        kind=:executable,
        gate=:context,
        fingerprint="87b3e645eac505f58242fd568195c3a8f052e8adc21112c14de7e3e9469f001c",
        source="",
        note="Owned server; a program that stays until its output is on the screen",
    ),
    ("src/program.jl", 2) => (
        kind=:executable,
        gate=:context,
        fingerprint="ecd55647d1c50905521c0a635e2de6680ea049d90bad023636d28657afc173ef",
        source="",
        note="Owned server; a literal argv run to its exit status",
    ),
)

const DOC_PROGRAMS = Dict(
    "examples/owned_capture.jl"=>"owned tmux: create, capture and cleanup",
    "examples/shared_windows.jl"=>"owned tmux: shared links and captured predicates",
    "examples/control_cancel.jl"=>"owned tmux: cancellation and control cleanup",
    "examples/output_stream.jl"=>"owned tmux: output observation and baseline",
    "examples/command_completion.jl"=>"owned tmux: authored completion marker and child exit status",
    "packages/LibTmuxWorkspace/examples/plan.jl"=>"pure planning of the shipped configuration",
    "packages/LibTmuxWorkspace/examples/owned_load.jl"=>"owned tmux: apply, freeze and cleanup",
)

function shipped_documents(root)
    files = [joinpath(root, name) for name in readdir(root) if endswith(name, ".md")]
    for entry in ("docs", "examples", "packages", "benchmark")
        base = joinpath(root, entry)
        isdir(base) || continue
        for (directory, directories, names) in walkdir(base)
            filter!(
                name ->
                    !(name in ("build", "results", "__pycache__", "node_modules", ".git")),
                directories,
            )
            # The pages of libtmux.org are built and checked with that site instead.
            directory == joinpath(root, "docs") && filter!(!=("pages"), directories)
            append!(
                files,
                [joinpath(directory, name) for name in names if endswith(name, ".md")],
            )
        end
    end
    sources = [joinpath(root, "src"), joinpath(root, "ext")]
    for package in readdir(joinpath(root, "packages"))
        append!(
            sources,
            [joinpath(root, "packages", package, entry) for entry in ("src", "ext")],
        )
    end
    for base in sources
        isdir(base) || continue
        for (directory, _, names) in walkdir(base)
            append!(
                files,
                [joinpath(directory, name) for name in names if endswith(name, ".jl")],
            )
        end
    end
    return sort!(unique!(files))
end

function shipped_programs(root)
    bases = [joinpath(root, "examples")]
    append!(
        bases,
        [
            joinpath(root, "packages", name, "examples") for
            name in readdir(joinpath(root, "packages"))
        ],
    )
    files = String[]
    for base in bases
        isdir(base) || continue
        for (directory, _, names) in walkdir(base), name in names
            endswith(name, ".jl") && push!(files, relpath(joinpath(directory, name), root))
        end
    end
    return sort!(files)
end

"Programs that read a variable meant for this repository's tests, not for a reader."
function test_variable_programs(root, programs)
    return filter(programs) do program
        occursin("LIBTMUX_TEST_", read(joinpath(root, program), String))
    end
end

function derived_source(entry, root)
    matched = match(r"(?s)read\(joinpath\(@__DIR__,\s*(.*?)\),\s*String\)", entry.code)
    matched === nothing &&
        error("Derived fence must read one literal example path: $(entry.path)")
    arguments = matched.captures[1]
    parts = [part.captures[1] for part in eachmatch(r"\"([^\"]+)\"", arguments)]
    !isempty(parts) && occursin(r"^[\s,]*$", replace(arguments, r"\"[^\"]+\""=>"")) ||
        error("Derived example path must contain literal components")
    return relpath(normpath(joinpath(root, dirname(entry.path), parts...)), root)
end

function syntax_error(value)
    return value isa Expr &&
           (value.head in (:error, :incomplete) || any(syntax_error, value.args))
end

function validate_snippets(entries, specifications, root)
    observed = Set((entry.path, entry.ordinal) for entry in entries)
    expected = Set(keys(specifications))
    observed == expected || error(
        "Snippet inventory changed; unclassified=$(sort!(collect(setdiff(observed, expected)))), missing=$(sort!(collect(setdiff(expected, observed))))",
    )
    for entry in entries
        spec = specifications[(entry.path, entry.ordinal)]
        entry.fingerprint == spec.fingerprint || error(
            "Snippet changed at $(entry.path):$(entry.line); review its classification and runtime gate before updating the fingerprint",
        )
        if spec.kind === :derived
            source = derived_source(entry, root)
            source == spec.source && haskey(DOC_PROGRAMS, source) || error(
                "Derived snippet does not reference its registered executable program",
            )
            isfile(joinpath(root, source)) || error("Derived example is missing: $source")
        elseif spec.gate === :doctest
            entry.language == "jldoctest" ||
                error("Pure executable snippets must use doctests")
        elseif spec.gate === :context || spec.kind === :illustrative
            syntax_error(Meta.parseall(entry.code; filename=entry.path)) &&
                error("Contextual snippet has invalid Julia syntax: $(entry.path)")
        else
            error("Unknown snippet classification")
        end
    end
    return entries
end

function linked_programs(documents, root)
    linked = Set{String}()
    for path in documents
        endswith(path, ".md") || continue
        for matched in eachmatch(r"\[[^\]]+\]\(([^)]+)\)", read(path, String))
            target = first(split(matched.captures[1], '#'; limit=2))
            endswith(target, ".jl") || continue
            push!(linked, relpath(normpath(joinpath(dirname(path), target)), root))
        end
    end
    return linked
end

function doc_example_check(; root=DOC_EXAMPLE_ROOT)
    documents = shipped_documents(root)
    entries = NamedTuple[]
    for path in documents
        append!(entries, document_fences(read(path, String), relpath(path, root)))
    end
    validate_snippets(entries, DOC_SNIPPETS, root)
    programs = shipped_programs(root)
    programs == sort!(collect(keys(DOC_PROGRAMS))) ||
        error("Executable example inventory changed")
    readers = test_variable_programs(root, programs)
    isempty(readers) ||
        error("Shipped programs read a test-only variable: $(join(readers, ", "))")
    links = linked_programs(documents, root)
    all(program -> program in links, programs) ||
        error("Every shipped Julia program needs a documentation link")
    return entries
end

function inventory_text(entries)
    output = IOBuffer()
    println(output, "# Julia example inventory\n")
    println(
        output,
        "Generated by `dev/check-doc-examples.jl inventory`. The fast `check` command",
    )
    println(
        output,
        "checks discovery, reviewed snippet fingerprints, literal example inclusions,",
    )
    println(output, "and program links. It does not establish runtime correctness.\n")
    println(
        output,
        "| Document and Julia fence | Class | Runtime gate | Source or prerequisite |",
    )
    println(output, "| --- | --- | --- | --- |")
    for entry in entries
        spec = DOC_SNIPPETS[(entry.path, entry.ordinal)]
        location = "[$(entry.path)](../$(entry.path)) ($(entry.ordinal))"
        detail = isempty(spec.source) ? spec.note : "[$(spec.source)](../$(spec.source))"
        gate = if spec.gate === :doctest
            "snippet doctests"
        elseif spec.gate === :context
            "owned-context runner"
        elseif spec.kind === :derived
            "external example runner"
        else
            "exact snippet not executed"
        end
        println(output, "| $location | $(spec.kind) | $gate | $detail |")
    end
    println(output, "\n## Executable programs\n")
    println(
        output,
        "The external consumer checker discovers and executes all programs from",
    )
    println(
        output,
        "exported packages. Preparation and normal runtime execution are separate",
    )
    println(output, "from this inventory check.\n")
    println(output, "| Program | Behavior |")
    println(output, "| --- | --- |")
    for path in sort!(collect(keys(DOC_PROGRAMS)))
        println(output, "| [$path](../$path) | $(DOC_PROGRAMS[path]) |")
    end
    println(output, "\n## Runtime boundaries\n")
    println(output, "`dev/check-doc-examples.jl doctest` runs the pure fences exactly as")
    println(
        output,
        "shipped through Documenter, with a private copy of the workspace fixture.",
    )
    println(output, "Use the prepared quality project containing Documenter, JSON and both")
    println(output, "consumer packages; dependency resolution stays outside the check.\n")
    println(output, "Derived fences read their executable programs directly during the")
    println(
        output,
        "manual build. `dev/check-consumers.jl examples STAGE` supplies their separate",
    )
    println(
        output,
        "owned-tmux runtime check. `dev/check-consumers.jl launchers STAGE` checks both",
    )
    println(
        output,
        "installed consumer launchers; shell command blocks are not Julia fences.\n",
    )
    println(output, "`dev/check-doc-examples.jl contextual` executes all contextual fences")
    println(
        output,
        "exactly as shipped with an owned tmux server, captured rows, a private",
    )
    println(
        output,
        "workspace file and installation directory. It checks results and cleanup.\n",
    )
    println(
        output,
        "The scan includes Markdown and library source docstrings. Documenter reference",
    )
    println(
        output,
        "directives such as `@autodocs` are not displayed Julia examples; their source",
    )
    println(
        output,
        "docstring fences are included here. The manual build runs in CI; an unfamiliar",
    )
    println(
        output,
        "Julia developer's task walkthrough can supplement the automated checks.",
    )
    return String(take!(output))
end

function run_snippet_doctests(entries)
    @eval import Documenter
    mktempdir(; prefix="libtmux-julia-doctests-") do directory
        source = joinpath(directory, "src")
        mkpath(source)
        mkpath(joinpath(directory, "examples"))
        cp(
            joinpath(
                DOC_EXAMPLE_ROOT,
                "packages",
                "LibTmuxWorkspace",
                "examples",
                "workspace.yaml",
            ),
            joinpath(directory, "examples", "workspace.yaml"),
        )
        selected = filter(
            entry -> DOC_SNIPPETS[(entry.path, entry.ordinal)].gate === :doctest,
            entries,
        )
        for (index, entry) in enumerate(selected)
            write(
                joinpath(source, "snippet$index.md"),
                "# $(entry.path), Julia fence $(entry.ordinal)\n\n```$(entry.info)\n$(entry.code)```\n",
            )
        end
        Base.invokelatest(directory) do root
            return Documenter.makedocs(;
                root,
                source="src",
                build="build",
                doctest=:only,
                modules=Module[],
                remotes=nothing,
                sitename="Shipped Julia snippets",
            )
        end
        return println(
            "PASS ",
            length(selected),
            " exact shipped doctest fences; no tmux started",
        )
    end
end

# The text block that follows a Julia fence documents what the fence prints.
function documented_output(entry; root=DOC_EXAMPLE_ROOT)
    lines = split(replace(read(joinpath(root, entry.path), String), "\r\n"=>"\n"), '\n')
    index = entry.line + count(==('\n'), entry.code) + 2
    while index <= length(lines) && isempty(strip(lines[index]))
        index += 1
    end
    index <= length(lines) && strip(lines[index]) == "```text" || return nothing
    body = String[]
    index += 1
    while index <= length(lines) && !occursin(r"^```\s*$", lines[index])
        push!(body, lines[index])
        index += 1
    end
    return join(body, '\n') * "\n"
end

function output_difference(entry, expected, observed)
    expected === nothing && return nothing
    strip(expected) == strip(observed) && return nothing
    return "$(entry.path):$(entry.line) printed $(repr(strip(observed))), not the documented $(repr(strip(expected)))"
end

function run_contextual_snippets(entries)
    @eval import LibTmux, LibTmuxWorkspace, Tables
    selected = Dict(
        (entry.path, entry.ordinal) => entry for
        entry in entries if DOC_SNIPPETS[(entry.path, entry.ordinal)].gate === :context
    )
    executed = Set{Tuple{String,Int}}()
    printed = Dict{Tuple{String,Int},String}()
    workspace = Module(gensym(:ShippedDocExamples))
    execute(key) = begin
        push!(executed, key)
        entry = selected[key]
        value = Ref{Any}(nothing)
        printed[key] = mktemp() do path, file
            redirect_stdout(file) do
                return value[] = Base.include_string(workspace, entry.code, entry.path)
            end
            flush(file)
            return read(path, String)
        end
        value[]
    end
    bind(name, value) = Core.eval(workspace, Expr(:(=), name, QuoteNode(value)))
    endpoint = Ref{String}()
    tmux_executable = get(ENV, "LIBTMUX_TEST_TMUX", "tmux")
    # Control acquisition needs tmux 3.7; the README snippets that use it are
    # reported as skipped below it.
    control = Base.invokelatest(
        LibTmux._version_at_least,
        last(split(readchomp(`$tmux_executable -V`))),
        Base.invokelatest(getproperty, LibTmux, :CONTROL_MINIMUM_TMUX),
    )
    # Owned programs have a release of their own; the fences that run one are
    # reported as skipped below it.
    program_minimum = Base.invokelatest(getproperty, LibTmux, :PROGRAM_MINIMUM_TMUX)
    programs = Base.invokelatest(
        LibTmux._version_at_least,
        last(split(readchomp(`$tmux_executable -V`))),
        program_minimum,
    )
    skipped = Set{Tuple{String,Int}}()
    control || union!(skipped, [("README.md", 7), ("README.md", 11)])
    programs || union!(skipped, [("src/program.jl", 1), ("src/program.jl", 2)])
    # Only checked-in example source is executed; no caller data becomes code.
    Base.invokelatest() do
        mktempdir(; prefix="ltj-doc-readme-") do directory
            tmux = something(Sys.which(get(ENV, "LIBTMUX_TEST_TMUX", "tmux")))
            symlink(realpath(tmux), joinpath(directory, "tmux"))
            withenv("PATH"=>directory * ":" * ENV["PATH"], "TMPDIR"=>directory) do
                execute(("README.md", 1))
                captured = Base.invokelatest(getproperty, workspace, :snap)
                @assert only(LibTmux.sessions(captured)).name == "demo"
                @assert length(LibTmux.panes(captured)) == 2
                @assert isempty(strip(Base.invokelatest(getproperty, workspace, :screen)))
                @assert !ispath(dirname(captured.identity.socket_path))
                execute(("README.md", 2))
                ids = execute(("README.md", 3))
                @assert ids == [only(filter(p -> p.active, LibTmux.panes(captured))).id]
                execute(("README.md", 4))
                execute(("README.md", 6))
                @assert Base.invokelatest(getproperty, workspace, :top_height) == 6
                waited = execute(("README.md", 8))
                @assert occursin("ready-now", waited)
                guide = execute(("docs/src/observations.md", 2))
                @assert occursin("ready-now", guide.text)
                execute(("README.md", 9))
                execute(("README.md", 10))
                if control
                    execute(("README.md", 7))
                    echoed = Base.invokelatest(getproperty, workspace, :echoed)
                    @assert echoed == "hello from Julia"
                    screens = execute(("README.md", 11))
                    @assert length(screens) == 2 &&
                            all(screen -> isempty(strip(screen)), screens)
                else
                    println(
                        "SKIPPED README.md fences 7, 11: control acquisition needs tmux 3.7",
                    )
                end
                execute(("README.md", 14))
                columns = Base.invokelatest(getproperty, workspace, :columns)
                @assert columns.current_command == ["cat", "cat"]
                @assert columns.id == [pane.id for pane in LibTmux.panes(captured)]
                # These fences start a server of their own, so they run here,
                # where the tmux under test is the one on PATH.
                if programs
                    @assert execute(("src/program.jl", 1)) == (3, "ready\n")
                    @assert execute(("src/program.jl", 2)) == 7
                else
                    println(
                        "SKIPPED src/program.jl fences 1, 2: owned programs need tmux ",
                        program_minimum,
                    )
                end
                @assert readdir(directory) == ["tmux"]
            end
        end
        LibTmux.with_server(; tmux=get(ENV, "LIBTMUX_TEST_TMUX", "tmux")) do server
            endpoint[] = dirname(server.socket_path)
            LibTmux.new_session(server; name="doc-context", command=["/bin/cat"])
            snap = LibTmux.snapshot(server)
            pane = only(LibTmux.panes(snap))
            bind(:server, server)
            bind(:pane_ref, pane.ref)
            execute(("docs/projections.md", 1))
            rows = Base.invokelatest(() -> getproperty(workspace, :pane_rows)(snap))
            @assert length(rows) == 1 && only(rows).id == pane.id
            @assert only(rows).width == pane.width
            execute(("docs/projections.md", 2))
            columns = Base.invokelatest(() -> getproperty(workspace, :pane_columns)(snap))
            @assert columns.id == [pane.id]
            @assert columns.current_command == [pane.current_command]
            execute(("src/operations.jl", 1))
            formats = execute(("src/formats.jl", 1))
            @assert length(formats) == 3
            @assert formats[1].value == pane.width && formats[2].value === true
            @assert !isempty(formats[3].value)
            mktempdir(; prefix="libtmux-julia-doc-context-") do directory
                path = "packages/LibTmuxWorkspace/README.md"
                configuration = first(
                    document_fences(
                        read(joinpath(DOC_EXAMPLE_ROOT, path), String),
                        path;
                        languages=("yaml",),
                    ),
                ).code
                write(joinpath(directory, "workspace.yaml"), configuration)
                cd(directory) do
                    execute(("packages/LibTmuxWorkspace/README.md", 1))
                    execute(("packages/LibTmuxWorkspace/README.md", 4))
                    result = Base.invokelatest(getproperty, workspace, :result)
                    @assert result.status === :complete
                    observed = LibTmux.snapshot(server)
                    @assert any(
                        session -> session.name == "example",
                        LibTmux.sessions(observed),
                    )
                    @assert length(LibTmux.panes(observed)) == 3
                    execute(("packages/LibTmuxWorkspace/README.md", 5))
                    @assert length(LibTmux.panes(LibTmux.snapshot(server))) == 3
                    execute(("packages/LibTmuxWorkspace/README.md", 6))
                    document = Base.invokelatest(getproperty, workspace, :document)
                    @assert document.data["session_name"] == "example"
                    @assert [
                        window["window_name"] for window in document.data["windows"]
                    ] == ["editor"]
                    bind(:bin_directory, joinpath(directory, "bin"))
                    launcher = execute(("packages/LibTmuxWorkspace/README.md", 7))
                    @assert isfile(launcher) && !islink(launcher)
                    @assert dirname(launcher) == joinpath(directory, "bin")
                end
            end
        end
    end
    @assert !ispath(endpoint[])
    @assert executed == setdiff(Set(keys(selected)), skipped)
    for key in sort!(collect(executed))
        problem =
            output_difference(selected[key], documented_output(selected[key]), printed[key])
        problem === nothing || error(problem)
    end
    check_sandbox_clean()
    return println(
        "PASS ",
        length(executed),
        " exact contextual fences and owned cleanup",
        control ? "" : " (control fences skipped)",
        programs ? "" : " (program fences skipped)",
    )
end

function doc_example_self_test()
    text = "```text\n```julia\n```\n\n~~~~julia\nx = 1\n~~~~\n"
    entries = document_fences(text, "owned.md")
    @assert length(entries) == 1
    @assert only(entries).code == "x = 1\n"
    @assert only(entries).line == 5
    failure = try
        document_fences("```julia\nx = 1\n", "unclosed.md")
        nothing
    catch error
        error
    end
    @assert failure isa ErrorException
    spec = (
        kind=:illustrative,
        gate=:none,
        fingerprint=only(entries).fingerprint,
        source="",
        note="fixture",
    )
    catalog = Dict(("owned.md", 1)=>spec)
    validate_snippets(entries, catalog, DOC_EXAMPLE_ROOT)
    changed = document_fences("```julia\nx = 2\n```\n", "owned.md")
    for (candidate, specifications) in ((changed, catalog), (entries, empty(catalog)))
        failed = try
            validate_snippets(candidate, specifications, DOC_EXAMPLE_ROOT)
            false
        catch
            true
        end
        @assert failed
    end
    println(
        "PASS fence boundaries, unclosed fences, unclassified snippets and reviewed-content drift",
    )
    mktempdir() do directory
        write(
            joinpath(directory, "printed.md"),
            "```julia\nprintln(1)\nprintln(2)\n```\n\n```text\n1\n2\n```\n\n" *
            "```julia\nprintln(3)\n```\n\nNo output block follows.\n",
        )
        fences =
            document_fences(read(joinpath(directory, "printed.md"), String), "printed.md")
        shown, silent = fences
        expected = documented_output(shown; root=directory)
        @assert expected == "1\n2\n"
        @assert documented_output(silent; root=directory) === nothing
        @assert output_difference(shown, expected, "1\n2\n") === nothing
        @assert output_difference(silent, nothing, "anything") === nothing
        differs = output_difference(shown, expected, "1\n3\n")
        @assert differs !== nothing && occursin("not the documented", differs)
    end
    println("PASS documented output is found, compared and reported when it differs")
    mktempdir() do directory
        write(joinpath(directory, "clean.jl"), "with_server() do server\nend\n")
        write(
            joinpath(directory, "reads.jl"),
            "with_server(; tmux=get(ENV, \"LIBTMUX_TEST_TMUX\", \"tmux\")) do server\nend\n",
        )
        found = test_variable_programs(directory, ["clean.jl", "reads.jl"])
        @assert found == ["reads.jl"]
    end
    return println("PASS a shipped program that reads a test-only variable is reported")
end

function doc_examples_main(arguments)
    mode = isempty(arguments) ? "check" : only(arguments)
    mode in ("check", "inventory", "write", "doctest", "contextual", "self-test") || error(
        "usage: check-doc-examples.jl [check|inventory|write|doctest|contextual|self-test]",
    )
    mode == "self-test" && return doc_example_self_test()
    entries = doc_example_check()
    inventory = inventory_text(entries)
    destination = joinpath(DOC_EXAMPLE_ROOT, "docs", "example-inventory.md")
    if mode == "inventory"
        print(inventory)
    elseif mode == "write"
        write(destination, inventory)
        println("Updated docs/example-inventory.md")
    else
        isfile(destination) && read(destination, String) == inventory || error(
            "Example inventory is stale; run the write mode after reviewing snippet metadata",
        )
        mode == "doctest" && run_snippet_doctests(entries)
        mode == "contextual" && run_contextual_snippets(entries)
        check_sandbox_clean()
        println(
            "PASS discovery/drift: ",
            length(entries),
            " Julia fences and ",
            length(DOC_PROGRAMS),
            " programs; runtime gates remain separate",
        )
    end
end

abspath(PROGRAM_FILE) == (@__FILE__) && doc_examples_main(ARGS)
