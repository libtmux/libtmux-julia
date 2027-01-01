# Compatibility

The minimums are Julia 1.13.1 and tmux 3.3a. Core, MCP and workspace packages
share them. A few operations need a newer tmux and refuse on older ones, as the
optional capabilities below list; the rest of the library keeps working on
3.3a.

Linux, including WSL, is the supported platform. macOS and psmux are not
tested. The
[CI result for a commit](https://github.com/libtmux/libtmux-julia/actions/workflows/julia.yml)
shows what ran. Tested tmux releases:

- **Supported:** 3.3a, 3.4, 3.5a, 3.6b, 3.7, 3.7a, 3.7b, 3.7c and 3.8. A release
  tag runs them all; a pull request runs the oldest and the newest.
- **Refused:** 3.0a, 3.1c, 3.2a and 3.3 stay as rejection cells. The library
  must refuse each one and change nothing.

## Version refusal

Ordinary operations need tmux 3.3a. The first subprocess command to an
endpoint reads the connected daemon's release, not the client's `-V` report.
Later commands to the same executable and endpoint skip that read and run
behind a fence: each is checked against the release it was admitted for.

[`UnsupportedTmuxVersion`](@ref) is raised before the command has any effect
when:

- the daemon is below 3.3a, or its release is unreadable;
- the daemon was replaced after the version check;
- the daemon or client is tmux 3.1 or older, which has no `run-shell -C`.

Release comparison:

- Patch letters count, so 3.3 is below the floor.
- `next-X.Y` and `X.Y-rc` rank below `X.Y`.
- A bare `master` or OpenBSD report names no release and is refused as
  unrecognized.

More behavior:

- A fence mismatch, a vanished endpoint or a tmux 3.1 or older answer drops the
  remembered release, and the next read decides.
- Reading the release fires no `after-*` or `command-error` hook.
- An endpoint with no daemon is checked against the `-V` report of the
  executable that would start it, and `kill-server` on such an endpoint does
  nothing.

Each refusal says to upgrade tmux and restart the server, or pin the previous
libtmux release.

## Optional capabilities

Some operations need a newer daemon than the 3.3a floor. Each requirement
belongs to its operation, is decided from the connected daemon before the
operation has an effect, and raises `UnsupportedCapability` naming the
release. Ordinary subprocess operations stay available on 3.3a.

| Feature | Requirement | Below it | State |
| --- | --- | --- | --- |
| Control acquisition: `open_control`, control batches, output streams, format subscriptions and the MCP waiting tools' control path | tmux 3.7 | Refused before any attach client starts; the MCP waiting tools poll the screen instead | Tested on every CI release |
| Named-buffer deletion and renaming: `load_buffer`, `delete_buffer`, raw `delete-buffer -b` and `set-buffer -n` | tmux 3.4 | Refused before any buffer exists or changes | Tested on every CI release |
| The clipboard query `refresh-client -l`, which stops a 3.3a server at once with an attached client whose terminal has the `Ms` clipboard capability, such as `xterm-256color` or `tmux-256color`, and a 3.4 to 3.6 server when that client leaves before its terminal answers | tmux 3.6a | Refused before dispatch | Reproduced on 3.3a to 3.6 |
| `:` or `.` in session and window names | Not tmux 3.7 | Refused for that exact release before dispatch | Tested on 3.7 and its neighbours |
| `break-pane` without a window name | Not tmux 3.7 | Refused for that exact release, which stops on it and ignores `-n`, so `break_pane` renames the window afterwards | Tested on 3.7 |
| Mirrored layouts | tmux 3.5 | Refused before dispatch | Tested |
| JSON layouts | tmux 3.8 | Refused before dispatch | Tested |
| Owned programs: `run_program`, `start_program` and `with_program` | tmux 3.7 | Refused before any pane exists | Tested on every CI release |

Short control attaches crash tmux servers before 3.7, which is why acquisition
is decided first. Exact-name buffer deletion can act on an unrelated buffer
before 3.4 when the name is missing. Layout strings are validated before
dispatch on every release, because 3.3a stops on an invalid one.

Owned programs ([`run_program`](@ref), [`start_program`](@ref) and
[`with_program`](@ref)) read the exit status and the output from the pane that
`remain-on-exit` keeps. tmux marks the pane exited when it collects the program
([3.7 `server.c`](https://github.com/tmux/tmux/blob/3.7/server.c#L486-L507))
and closes the pane's terminal
([3.7 `server-fn.c`](https://github.com/tmux/tmux/blob/3.7/server-fn.c#L325-L334))
unless it then sees bytes pending there. Through 3.6b it looks for pending
bytes only when the pane has a pipe open
([3.6b `window.c`](https://github.com/tmux/tmux/blob/3.6b/window.c#L370-L384)),
and from 3.7 for every pane
([3.7 `window.c`](https://github.com/tmux/tmux/blob/3.7/window.c#L372-L384),
[3.7 `CHANGES`](https://github.com/tmux/tmux/blob/3.7/CHANGES?plain=1#L50)),
which is why owned programs need 3.7.

The end of a program's output can still be missing from
[`ProgramResult`](@ref) when the program exits right after writing. This was
seen on tmux 3.7, 3.7c and 3.8, so that look does not always see what the
program wrote; why is not established. The exit status and signal are exact. A
program whose output must be complete stays until the output is on its screen.

Every read of a [`Program`](@ref), and the removal of its pane, compares the
pane's process and command with the ones recorded at the start. tmux makes that
comparison in the command that removes the pane, so a pane that something else
respawned stays. Before 3.8 the pane names its process after the exit too
([3.7 `format.c`](https://github.com/tmux/tmux/blob/3.7/format.c#L2281-L2287)).
tmux 3.8 names none once the pane's terminal is closed
([3.8 `format.c`](https://github.com/tmux/tmux/blob/3.8/format.c#L2579-L2585)).
There `fetch` and `close` cannot tell the program from a second run of the same
command that has already exited.

`kill` still reaches a program that closed its terminal and runs on, through a
shell job on the server's host. tmux drops the collected status when a pane is
respawned or emptied
([3.8 `spawn.c`](https://github.com/tmux/tmux/blob/3.8/spawn.c#L349)), so a pane
without a status does not prove that the program runs, and the process ID can
belong to somebody else by then. The job therefore signals the ID only while
that process is a child of the tmux server, as a program is until tmux has
collected it. It asks `ps`, or `/proc` on a Linux whose `ps` takes no `-p`.

From 3.8a an emptied pane has no terminal name either
([3.8b `spawn.c`](https://github.com/tmux/tmux/blob/3.8b/spawn.c#L459-L466)),
and tmux reports no end for a program that was still running in it. `wait`,
`fetch` and `kill` then raise [`ProgramLost`](@ref), and `close` leaves the pane.
On 3.8 itself `close` removes an emptied pane.

From 3.7 tmux stops a format after 100 ms and prints what it has by then
([3.7 `format.c`](https://github.com/tmux/tmux/blob/3.7/format.c#L4193-L4206)),
as on a machine that is starved. The calls of a `Program` tell a report that was
cut off from a whole one and ask again within their deadline. A start fails and
leaves no pane when tmux cuts off the reply that names the pane, its check that
the pane is still the start's own, or the process ID that the start records on
it.

tmux keeps the terminal of a program that has exited open while the command of
a `pipe-pane` still has output to read
([3.7 `window.c`](https://github.com/tmux/tmux/blob/3.7/window.c#L372-L384)), and
a pane that is removed before that loses the rest. `wait`, `fetch` and
[`run_program`](@ref) therefore wait for such a pipe, a user's too, and return
the exit status shortly before their deadline when it is still not done. `close`
does not wait for it.

The raw command paths meet the same requirements as the typed operations: a
command line given to `run_command`, `run_batch` or `run_group` is resolved the
way tmux resolves it, including aliases, unique prefixes and `;` lists, before
it is sent. Command strings that tmux parses itself are not inspected,
so a refused command that is nested reaches tmux unchanged.

### Nested commands

The body of `if-shell`, `run-shell -C`, a `{ }` block and a key binding are
parsed by tmux, not by this library. Only the first word of each command is
read, after the line given to `run_command`, `run_batch` or `run_group` is
split at `;`. These refused commands behave as follows when nested:

| Command | Releases | Failure class |
| --- | --- | --- |
| `break-pane` without `-n` | exact tmux 3.7 | the server exits |
| `select-layout` with an invalid string that has no checksum | 3.3 and 3.3a | the server exits |
| `refresh-client -l` | below 3.6a | the server exits: at once on 3.3a with an attached client whose terminal has the `Ms` clipboard capability, such as `xterm-256color` or `tmux-256color`, and on 3.4 to 3.6 when that client leaves before its terminal answers |
| `delete-buffer -b NAME` for a missing name | below 3.4 | the newest buffer is deleted instead |
| `set-buffer -n` | below 3.4 | the newest buffer is renamed when `-b` names no buffer |

For example, on exact 3.7 `run_command(server, "if-shell", "-F", "1",
"break-pane -d")` raises `CommandError` (`server exited unexpectedly`) and the daemon is gone afterwards, while a direct
`break-pane -d` is refused with `UnsupportedCapability`. Tmux 3.7a fixed the
crash ([CHANGES](https://github.com/tmux/tmux/blob/3.7a/CHANGES#L3)); 3.7 tests
the name the wrong way round in
[`cmd-break-pane.c`](https://github.com/tmux/tmux/blob/3.7/cmd-break-pane.c#L117-L124).
The default `prefix !` binding also runs a nameless `break-pane`
([`key-bindings.c`](https://github.com/tmux/tmux/blob/3.7/key-bindings.c#L358)),
which ends the server on 3.7; rebind it with `-n` or use 3.7a. Do not rely on
the library to refuse any of these inside a nested string or a key binding.
On exact 3.7, name every nested or key-bound `break-pane` with `-n`, or
upgrade to 3.7a.

Tmux 3.6a fixed the clipboard-query crash by deleting the clipboard timer when
the tty stops (the `event_del` line in
[CHANGES](https://github.com/tmux/tmux/blob/3.6a/CHANGES#L21), `tty_stop_tty`
in `tty.c`).

### Shell jobs that outlast their client

From 3.5 to 3.7c the tmux server exits, with every session, when a job of
`run-shell` prints or fails after its client has gone: tmux prints to that
client ([3.7 `file.c`](https://github.com/tmux/tmux/blob/3.7/file.c#L183-L191)),
and only 3.8 checks that it is still there
([3.8 `file.c`](https://github.com/tmux/tmux/blob/3.8/file.c#L183-L192)).
A timeout or a cancellation ends the client, as the end of your own process can.
On these releases give `run_command(server, "run-shell", ...)` a job that prints
nothing and succeeds, or pass `-b`, or use `if-shell`, whose job may print and
fail. Owned programs send their signals from `if-shell`.

`paste_bytes`, `paste_text` and workspace commands that paste work on 3.3a.
Before 3.4 the paste itself deletes its staging buffer (`paste-buffer -d`),
because deleting by a missing name can take an unrelated buffer; a paste that
fails after the buffer was loaded leaves that one named buffer behind.
`break_pane` reads the window back from the pane where tmux prints no ID for a
pane that is the last in its window (3.5 and earlier).

On releases without control support the MCP waiting tools poll `capture-pane`
every 100 ms with wrapped rows joined and report `source: "screen"`. A polled
screen cannot tell new output from old, so `send_keys_and_wait` needs more
occurrences of the text than the screen held before the keys were sent. On both
paths a pane or server that ends during the wait fails the call with code
`pane_died` and the output seen so far.

The core uses standard libraries. JSON and Tables integrations are optional
extensions. MCP and workspace dependencies remain in their own packages.

Local POSIX tmux is the transport scope. SSH, native Windows tmux, private
imsg access and Python workspace plugins are excluded. Query pushdown, portable
regex/Unicode folding, general execution DAGs and MCP HTTP remain deferred.
Native Julia regex works in ordinary local predicates.

MCP CLI startup and wait setup still acquire the full graph within an 8 MiB
reply bound. Larger replies are unsupported at those stages. A discovery scope
narrows a listing; it cannot bypass startup or wait setup.

```@raw html
<p>See <a href="../source/.github/CONTRIBUTING.md.html">the contributor guide</a> and
<a href="../source/docs/capabilities.toml.html">the support facts</a>
for scope and evidence.</p>
```
