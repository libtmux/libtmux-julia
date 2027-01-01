# Changelog

## Unreleased

#### `run_program` runs an argv and reports how it ended

`run_program(server, argv)` runs a program in a pane of its own, waits for it
to exit and returns a `ProgramResult`: the exit status or the signal that ended
it, and a tail of its output cut to `max_bytes`. `start_program` returns a
`Program` handle instead, for a program that needs input or a look at its
screen while it runs. `wait`, `fetch`, `kill` and `close` act on the handle,
and `with_program` closes it after a block. No shell reads the argv, so each
argument reaches the program unchanged. Closing removes the program's pane and
nothing else. `max_bytes=0` reads the exit status alone. When the pane is gone
or no longer holds the program, `wait`, `fetch` and `kill` raise `ProgramLost`,
and closing leaves the pane to what something else started in it.
The tmux server's host sends the signal of `kill`, also to a program that has
closed its terminal, and only while the process is a child of that server. A
`run_program` that passes its deadline or is cancelled ends the program with
`SIGTERM`, then `SIGKILL`, before it removes the pane, and so does a
`start_program` that fails once the program runs. When only the removal of the
pane fails, `ProgramCleanupError` keeps the result.

The three calls need tmux 3.7 or newer. An older daemon raises
`UnsupportedCapability` before any pane exists; the rest of the library keeps
its 3.3a floor. The status comes from the pane that tmux keeps under
`remain-on-exit`. The end of a program's output can be missing when the program
exits right after writing, as seen on tmux 3.7, 3.7c and 3.8; the exit status
and signal are exact.
`capabilities.json` lists the program run as `program-owned`, from 3.7, and the
literal argv of the creation operations as `program-argv`, from 3.3a. (#152)

#### A command of one element starts without a shell

`new_session`, `new_window`, `split_window` and the respawn operations start a
`command` of one element through `/usr/bin/env`. The `/bin/sh` they used before
can write its own warnings into the pane, as bash does for a locale that is not
installed. Only a name that holds `=` still goes through `/bin/sh`.
`pane_start_command` shows the new wrapper. A `CommandError` whose command
printed no diagnostic now names the hook that failed. (#152)

#### `libtmux-mcp` requires `ModelContextProtocol` `0.7.3`

`LibTmuxMCP` pins `ModelContextProtocol` to `=0.7.3` (previously `=0.7.1`). That
release needs HTTP.jl 1.10 or later, or HTTP.jl 2.13.5 or later, so an
environment that holds HTTP.jl below 1.10 has to let it move. The security
repairs in `0.7.2` concern servers that clients reach over HTTP and the text of
exceptions that tools throw; `libtmux-mcp` speaks stdio, and its tools return
their own errors. From `0.7.2` the SDK answers a call without a required
argument in plain text. `libtmux-mcp` keeps its structured error, with a `code`
such as `target_required`.

## 0.1.2-alpha.2 - 2026-12-20

#### `libtmux-mcp` requires `ModelContextProtocol` `0.7.1`

`LibTmuxMCP` pins `ModelContextProtocol` to `=0.7.1` (previously `=0.7.0`),
adopting the upstream `Base.close` transport interface, JSON3 file-path input
fix, and `null` `_meta.protocolVersion` rejection. Upstream prompt-template,
HTTP framing, and `HTTP 1.5.5` minimum fixes are also carried by `0.7.1`;
`libtmux-mcp` does not expose prompts or remote HTTP. (#133)

#### Closing a pull request deletes its documentation preview

`docs-preview-cleanup.yml` runs on `pull_request` when a same-repository pull
request closes, and deletes that pull request's preview. GitHub does not start
the job on `pull_request_target`.

#### `libtmux-mcp` states each tool's capability

Each tool in the `tools/list` reply carries
`_meta["com.git-pull.libtmux-mcp/capability"]`, the row the Go, TypeScript and
Swift servers state. It names the tool's `toolset` (`inspect`, `manage`,
`execute` or `teardown`), the `processReach` of its input (`none`, `pane-input`
or `pane-program`) and its `tmuxEffects` (`observe`, `change`, `delete`), so a
client can tell a read from a change and libtmux.org can show a tier. The
annotations are unchanged: they stay the conservative hints. `create_session`
is `pane-program` because it starts the program and arguments the caller gives
it, without a shell. `run_operations` states the widest toolset and reach, and
every effect, of the tools enabled beside it. (#109)

#### The shipped examples start the default `tmux`

The programs in `examples/` and `packages/LibTmuxWorkspace/examples/` call
`with_server()` and no longer read `LIBTMUX_TEST_TMUX`, a variable for this
repository's tests. They run the `tmux` on `PATH`; pass `tmux="/path/to/tmux"`
to `with_server` to run another executable. The check that runs each example
through an audited tmux now puts that executable first on `PATH`.

#### `kill_server` ends a server on request

`kill_server(server; confirm=true)` ends the tmux daemon at `server` with every
session in it and returns the `CommandResult`, so a caller no longer spells the
raw `kill-server` command. It raises `ArgumentError` and sends nothing without
`confirm=true`, and it refuses a `Server` that names no socket even when
confirmed, because tmux would then pick the caller's own server. `close` and
`with_server` still never send `kill-server`, and `close(owned)` remains the way
to end a daemon `open_server` started. Ending a server with no daemon returns an
empty successful result. (#94)

#### `libtmux-mcp --start-session` starts the server

`libtmux-mcp --start-session NAME` creates the session `NAME` before startup
captures panes. With no tmux server on the chosen socket, creating the session
starts one, so the launcher no longer needs `tmux new-session -d` first. An
existing session of that name is borrowed as it is. The server and the session
keep running after the launcher exits, as after `tmux new-session -d`. Without
the option the launcher still only borrows a running server. (#93)

## 0.1.1 - 2026-11-01

#### `Server` passes tmux no socket by default

`Server()` no longer needs `socket_path` or `socket_name`. With neither, it
reads `LIBTMUX_SOCKET_PATH` (tmux's `-S`), then `LIBTMUX_SOCKET` (`-L`), and
with neither set it passes tmux no socket, so tmux picks the server: the one
`TMUX` names inside tmux, otherwise its default socket. A socket named in the
call leaves both variables unread, a blank variable counts as unset, and naming
both `socket_path` and `socket_name` still raises. A `LIBTMUX_SOCKET` that holds
a slash raises, because it names a socket and not a path, and a relative
`LIBTMUX_SOCKET_PATH` becomes absolute against the working directory. The
variables are read from the new `env` keyword of `Server`, which is not the
environment a tmux command gets, and the choice is kept in the value when the
`Server` is built. A command whose server names no socket keeps `TMUX` and
`TMUX_PANE` in its environment so tmux can follow them, which also means a raw
command with no target acts on the caller's pane. A named socket still drops
both. `from_env` is unchanged and remains how to ask for the `TMUX` socket. Code
that relied on `Server()` raising now reaches the server tmux picks. A control
connection from a server that names no socket now checks the release of the
session's daemon, the one it attaches to. (#64)

#### Tests run in a private tmux sandbox

Every test runner, the doc-example checker, the benchmark drivers and each
matrix cell now remove `TMUX`, `TMUX_PANE` and every `LIBTMUX_SOCKET*` variable
and point `TMUX_TMPDIR` at a private directory of their own, so a tmux client
that names no socket cannot reach the server its caller sits in or the default
socket of the developer running the tests. A runner refuses to start when it
cannot make that directory, and the run fails when a test leaves a server or a
socket in it, after the server has been stopped. See the test sandbox section
of `CONTRIBUTING.md`. (#63)

## 0.1.1-alpha.2 - 2026-10-25

#### Wait for pane text below tmux 3.7

`wait_for_text(server, pane, text)` polls `capture-pane` on every supported tmux
release, joins wrapped rows, and raises `ScreenWaitEnded` carrying the screen
text read so far when the pane or server ends first. `watch_screen` takes the
entry read first and passes a `ScreenWatch` handle to its block, and the wait
returns a `ScreenWaitResult`. A pane from another server or an earlier
generation of the same one raises `CrossServerReference` or `StaleReference`.
(#48)

#### Nested command limit documented

The compatibility page lists the refused commands that tmux does not read
when they are nested in `if-shell`, `run-shell -C` or a key binding, with
their releases and failure class. On exact tmux 3.7, name every nested or
key-bound `break-pane` with `-n`, or upgrade to 3.7a. (#47)

#### Install docs name the release tag

The installation commands in the README, the installation guide and the MCP
and workspace READMEs use the `v0.1.1-alpha.1` tag, and the README names
`capabilities.json` as the capability manifest. (#44)

## 0.1.1-alpha.1 - 2026-10-24

#### Capabilities live in one registry and manifest

Every optional tmux check reads its release from one table: control mode,
named-buffer deletion and rename, the clipboard query that `refresh-client -l`
makes, layouts without a checksum, mirrored and JSON layouts, and the tmux 3.7
name and `break-pane` workarounds. `capabilities.json` at the repository root
is emitted from that table for the documentation site's capability pages. Run
`julia --project=. dev/emit-capabilities.jl` to rewrite it. Unit tests fail
when the file differs from the table, when a gate refuses at a release other
than its entry's, or when `docs/capabilities.toml` names a different
release. (#18)

#### Restore the tmux 3.3a minimum

The minimum tmux release is 3.3a again; 0.1.0 required 3.7c. Control
connections still need tmux 3.7 and named-buffer deletion needs 3.4. On older
releases those operations raise `UnsupportedCapability` before any effect, and
everything else keeps working, including pasting, which deletes its own
staging buffer before 3.4. (#41)

#### Raw tmux command lines meet the release requirements

`run_command`, `run_batch` and `run_group` refuse a command before sending it
when the release mishandles it: `delete-buffer -b` and `set-buffer -n`
below tmux 3.4, `refresh-client -l` below tmux 3.6a (it stops a 3.3a server at
once, and a 3.4 to 3.6 server when the attached client leaves before its
terminal answers), a `select-layout` string that 3.3a would stop on, and a
`break-pane` without `-n` on tmux 3.7. Commands are resolved the way tmux
resolves them, including aliases, prefixes and `;` lists. Command strings that
tmux parses itself, such as `if-shell` bodies, are not inspected. (#41)

#### `break_pane` works on every supported release

`break_pane` reads the window back from the pane where tmux up to 3.5 prints
nothing for a window's last pane, instead of failing after the move. On
exactly tmux 3.7, which stops on a nameless `break-pane` and ignores `-n`, it
requires a name and renames the window afterwards. (#41)

#### MCP waits poll the screen below tmux 3.7

`wait_for_text` and `send_keys_and_wait` poll the screen, joining wrapped rows,
on servers without control support and report such a match with
`source: "screen"`. A wait whose pane exits or whose server stops fails with
code `pane_died` and an `output` field holding the text seen so far, on both
paths, also while a second client keeps the stopped server alive. (#41)

#### Waits report an ended pane or server

`wait_for`, `wait_for_text` and `wait_for_quiet` raise the new
`OutputWaitEnded` when the pane has exited or the tmux server has stopped,
with the `reason` (`:pane_exited` or `:server_exited`) and the `text` the wait
had seen. Before, both came back as `ObservationLost` with advice to acquire a
new baseline, which cannot help when nothing is left to observe. A live pane
whose stream dropped still raises `ObservationLost`; code that caught
`ObservationLost` to detect a dead pane should catch `OutputWaitEnded`. (#41)

#### Plan workspaces with fewer allocations

Repeated workspace inspection and planning allocate less while preserving
plan contents and ordering. Direct record construction requires the exported
configuration, expanded-workspace and plan-step records. (#39)

#### Release installation checks use normal Julia compilation

Verify installed packages with Julia's normal compiler and cache behavior.
Child imports and launcher checks receive only their isolated environment,
so inherited credentials stay out of failure diagnostics.

#### Accept annotated release tags

The release check binds a tag push to its public tag object and the commit
it names. Annotated and lightweight tags retain the same metadata and trunk
checks.

## 0.1.0 - 2026-10-20

#### CI no longer runs macOS

The Julia workflow runs its Linux configurations only. macOS and psmux are
excluded from CI and current support; earlier platform results remain
historical evidence. (#34, #32)

#### The release workflow checks a tag install again

The job that installs a pushed release tag into a fresh Julia environment
read fields Pkg does not provide and failed after a successful install. It
now checks each installed package's name, version, source, revision and
tree, and its self-test is built from Pkg's own package fields. (#34)

#### Require Julia 1.13.1 and tmux 3.7c

Require Julia 1.13.1 and tmux 3.7c across the core, MCP and workspace packages.
Unsupported or replaced daemons are refused before effects. JSON layouts
require tmux 3.8. (#32)

#### Query captured state and scoped relationships

Inspect operational pane state, look up captured entities by identity, and
filter related entities with native Julia collections. Scoped observations
preserve coverage, ordering and the distinction between shared windows and
their session links. (#32)

#### Wait for output within a shared deadline

Wait for text, a predicate or an inactivity interval with a shared deadline
and cancellation. Concurrent callers keep their own registration budgets;
a text match or quiet output does not prove command success. (#32)

#### Maintain panes and inspect configuration

Maintain panes and inspect bounded option, environment, hook and buffer
inventories. Pane operations preserve literal window names, and callers
retain cancellation causes and cleanup failures. (#32)

#### Follow task-first guides and installation examples

Use task-first guides, executable tmux examples and native API references.
MCP and workspace installation recipes show how to bind their launchers to
the selected consumer project. (#32)

#### Identify CI failures and retain partial results

Identify the active file and nested testset, retain original failures and
partial artifacts, and continue independent files after failures. Linux
checks cover isolated installs and installed workflows, with bounded cleanup
and portable Julia caches. (#32)

## 0.1.0-alpha.2 - 2026-10-18

#### Require tmux 3.3a

`LibTmux` requires tmux 3.3a or newer, judged by the running tmux server's
version rather than the `tmux` executable's. Commands, owned server startup,
control attachment and the `LibTmuxWorkspace` attach refuse a server below
3.3a, including 3.3 and anything before 3.2, and a version report that names
no release, with `UnsupportedTmuxVersion` before the command has any effect.
Upgrade tmux and restart the server, or pin the previous release.
`kill-server` on an absent endpoint does nothing. The first command to an
endpoint reads the release; later commands skip the read, and a replaced or
vanished server drops the remembered release. `UnsupportedTmuxVersion` and
`MINIMUM_TMUX_VERSION` are new exports. (#17)

#### The version check runs no user hooks

Reading the server's version no longer runs a user's `after-display-message`
hook, and a server replaced after the check is refused before any command
runs. A control attach compares the server's identity without a hook too.
(#17)

#### Commands return when an exited client's pipes stay silent

`run_command` returns the output read so far once a client has exited and its
pipes stay silent for 250 ms. A tmux 3.0a or 3.1c server that keeps the
client's stdout open no longer holds the call until its deadline. (#17)

#### The option catalog starts at tmux 3.3a

The catalog drops its 3.2a and 3.3 metadata. `allow-passthrough`,
`destroy-unattached`, `pane-active-border-style` and `pane-border-style` still
need an exact pinned release. `window-linked`, `window-unlinked` and
`pane-border-format` are stable entries with one scope, and the catalog refuses
releases below the floor. (#17)

## 0.1.0-alpha.1 - 2026-09-21

#### Initial Julia package suite

Add `LibTmux`, a Julia-native tmux core with explicit server selection,
captured snapshots, callable criteria, and direct or control-mode operations.
Add `LibTmuxMCP` for local stdio tools and `LibTmuxWorkspace` for planning,
applying, and freezing the documented tmuxp-compatible YAML/JSON subset through
a CLI. The suite includes runnable examples, documentation, benchmarks,
and a selected Julia/tmux CI matrix. (#1)
