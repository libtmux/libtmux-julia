# Owned programs: a literal argv in a pane this package creates and keeps until
# the program's exit has been read. The pane starts with a placeholder so that
# `remain-on-exit` is set before the program can exit; `respawn-pane -k` then
# replaces the placeholder with the program.

# The placeholder needs only the shell the package already relies on. It waits
# on the pane's terminal and prints nothing. `name` is an argument it ignores,
# by which a start that never learned the pane's ID finds the pane again.
_program_placeholder(name) = ["/bin/sh", "-c", "read -r hold", name]
# The pane keeps the command it was started with in an option of its own, and
# tmux compares the two, so the command itself is never read back.
const _PROGRAM_OPTION = "@libtmux-program"
const _PROGRAM_FIELDS =
    "#{q:pane_id}-#{q:pane_dead}-#{q:pane_dead_status}-#{q:pane_dead_signal}-" *
    "#{q:pane_pid}-#{q:pid}-#{q:start_time}-#{q:history_size}-" *
    "#{==:#{pane_start_command},#{$_PROGRAM_OPTION}}|"

# True in tmux while `pane` holds the process `started` and tmux has not
# collected it. Until it is collected the ID cannot pass to another process, and
# tmux keeps the status or the signal from then on. tmux 3.8 names no process
# once the terminal is closed, which is no evidence against `started`.
_program_held(pane::PaneRef, started) =
    "#{==:#{pane_id}-#{pid}:#{start_time}-#{pane_dead_status}#{pane_dead_signal}-" *
    "#{==:#{pane_start_command},#{$_PROGRAM_OPTION}}-" *
    "#{?pane_pid,#{pane_pid},$started}," *
    "$(string(pane.id))-$(pane.server.generation)--1-$started}"

# The largest tail a caller may ask for, and the most one read may return. The
# last read can double the rows of one that was just short of the tail, and
# always takes the screen.
const _PROGRAM_TAIL_LIMIT = 67108864
const _PROGRAM_READ_LIMIT = 2 * _PROGRAM_TAIL_LIMIT + 8 * 1024^2

# tmux reports the signal that ended a program as a number, or as the
# platform's name for it where the C library has `sys_signame` (macOS and the
# BSDs). The names are in that family's numbering, where each is its index.
const _PROGRAM_SIGNALS = (
    "HUP",
    "INT",
    "QUIT",
    "ILL",
    "TRAP",
    "ABRT",
    "EMT",
    "FPE",
    "KILL",
    "BUS",
    "SEGV",
    "SYS",
    "PIPE",
    "ALRM",
    "TERM",
    "URG",
    "STOP",
    "TSTP",
    "CONT",
    "CHLD",
    "TTIN",
    "TTOU",
    "IO",
    "XCPU",
    "XFSZ",
    "VTALRM",
    "PROF",
    "WINCH",
    "INFO",
    "USR1",
    "USR2",
)

"""
    ProgramResult

What an owned program left behind, as `fetch` on its [`Program`](@ref) and
[`run_program`](@ref) return it. Exactly one of `exitcode` and `termsignal` is
an integer: `exitcode` is the program's exit status, and `termsignal` is the
number of the signal that ended it. The other is `nothing`. A program that tmux
could not start reports the exit status of the failed start, which is `1` for
an argv of two or more elements and the shell's `126` or `127` for one element.

`output` is the text the pane still held when the program exited: its history
and screen, with wrapped lines joined, invalid UTF-8 replaced and the blank
rows below the last line removed. It is cut to a tail of at most `max_bytes`
bytes. `dropped_bytes` is zero when `output` is all the pane held. Otherwise it
is at least one, and counts the bytes cut from the rows that were read for the
tail; the rows above those are not read and not counted. With `max_bytes=0`
nothing is read, so `output` is empty and `dropped_bytes` is zero whatever the
pane holds. Lines that left the pane's `history-limit` are gone and are not
counted.

The end of the output can be missing when the program exits right after
writing, because tmux can close the pane's terminal before it has read all the
program wrote. This was seen on tmux 3.7, 3.7c and 3.8.
The exit status and the signal are exact. Output that must be complete belongs
to a program that stays until the output is on its screen, as the example of
[`with_program`](@ref) does.

versionadded: 0.1.2
"""
struct ProgramResult
    exitcode::Union{Nothing,Int}
    termsignal::Union{Nothing,Int}
    output::String
    dropped_bytes::Int
end

"""
    Program

One program that [`start_program`](@ref) started in a pane of its own. `.pane`
is that pane's `PaneRef` and `.server` is its endpoint, so the pane operations
apply while the program runs: [`send_keys`](@ref) types into it and
[`wait_for_text`](@ref) reads its screen.

`wait` blocks until the program has exited, `fetch` returns its
[`ProgramResult`](@ref), `kill` signals it and `close` removes the pane.
The pane stays after the program exits so that its status and output can be
read; only `close`, or [`with_program`](@ref) and [`run_program`](@ref) on the
way out, removes it.

Programs run through a [`Server`](@ref), with one tmux client process for each
command. A [`ControlConnection`](@ref) has no program methods.

versionadded: 0.1.2
"""
mutable struct Program
    _server::Server
    _pane::PaneRef
    _pid::Int
    _lock::ReentrantLock
    _closed::Bool
end

Base.getproperty(program::Program, name::Symbol) =
    name === :server ? getfield(program, :_server) :
    name === :pane ? getfield(program, :_pane) : getfield(program, name)
Base.propertynames(::Program, private::Bool=false) =
    private ? (:server, :pane, fieldnames(Program)...) : (:server, :pane)
Base.isopen(program::Program) =
    lock(() -> !getfield(program, :_closed), getfield(program, :_lock))
Base.show(io::IO, program::Program) = print(
    io,
    "Program(pane=",
    repr(string(program.pane.id)),
    ", open=",
    isopen(program),
    ")",
)

_program_open(program::Program) =
    isopen(program) || throw(ArgumentError("the program's pane is closed"))

"""
    ProgramLost

Raised by `wait`, `fetch` and `kill` when the pane of a [`Program`](@ref) can
no longer answer for the program. `pane` is the pane's ID and `reason` is what
tmux reported:

- `:replaced`: the pane holds another process than the one
  [`start_program`](@ref) started, as after a `respawn-pane` from outside.
- `:pane_gone`: something else removed the pane.
- `:server_gone`: no server answers at the endpoint.

The call acted on nothing: it reports no status and signals no process.
`close` on the program still returns normally, and after `:replaced` it
removes the pane, which is the one `start_program` created.

`start_program` records the process ID and the command tmux gives for the pane,
and every read compares both. tmux 3.8 names no process once the pane's
terminal is closed, so there one replacement is not told apart: a run of the
very same command, as `respawn-pane -k` without a command starts, that has
exited or closed the terminal before the next read. `fetch` then reports the
status of that run.

versionadded: 0.1.2
"""
struct ProgramLost <: LibTmuxError
    pane::String
    reason::Symbol
end

function Base.showerror(io::IO, e::ProgramLost)
    print(io, "the program in pane ", repr(e.pane), " is lost: ")
    if e.reason === :server_gone
        print(io, "no server answers")
    elseif e.reason === :replaced
        print(io, "the pane holds another process than the one started")
    else
        print(io, "the pane no longer exists")
    end
end

function _program_signal(text::AbstractString)
    number = tryparse(Int, text)
    number === nothing || return number > 0 ? number : nothing
    name = uppercase(text)
    startswith(name, "SIG") && (name = name[4:end])
    findfirst(==(name), _PROGRAM_SIGNALS)
end

# `nothing` while the program runs, else `(exitcode, termsignal)`. tmux calls a
# pane dead once it has closed the terminal and collected the status, so a dead
# pane holds one of the two.
function _program_status(
    dead::AbstractString,
    status::AbstractString,
    signal::AbstractString,
)
    dead == "0" && return nothing
    dead == "1" || throw(ArgumentError("unreadable pane state"))
    if !isempty(signal)
        number = _program_signal(signal)
        number === nothing && throw(ArgumentError("unreadable signal"))
        return (nothing, number)
    end
    code = tryparse(Int, status)
    code === nothing && throw(ArgumentError("unreadable exit status"))
    (code, nothing)
end

# The fields of the marker line in `result`, or `nothing` without one. Only the
# read's own marker line counts: the fence in front of the command prints its
# own `unknown command:` line, and neither pane output nor a hook can forge a
# random marker. No field holds a `-`: each is a number, a pane ID or a signal
# name.
function _program_fields(result::CommandResult, marker::AbstractString)
    prefix = "unknown command: " * marker
    fields = nothing
    for line in _stderr_lines(result)
        startswith(line, prefix) || continue
        body = line[(ncodeunits(prefix)+1):end]
        endswith(body, "|") || continue
        parts = split(body[1:(end-1)], '-')
        length(parts) == 9 && (fields = parts)
    end
    fields
end

# Read one answer from `result` for the program that started as process
# `started` in `pane`.
function _program_parse(
    result::CommandResult,
    marker::AbstractString,
    pane::PaneRef,
    started::Int,
)
    target = string(pane.id)
    fields = _program_fields(result, marker)
    if fields === nothing
        # No answer: a capture of a pane that is gone stops the command line
        # before the marker, and a server that is gone runs nothing.
        gone = _screen_gone(decode_text(result.stderr; invalid=:replace))
        gone === nothing && throw(CommandError(result, "program"))
        throw(ProgramLost(target, gone === :server_exited ? :server_gone : :pane_gone))
    end
    id, dead, status, signal, pane_pid, pid, start_time, history, same = fields
    pid * ":" * start_time == pane.server.generation || throw(StaleReference(target))
    # With the pane gone tmux answers for the pane of an attached client, or
    # with empty fields when no client is attached.
    id == target || throw(ProgramLost(target, :pane_gone))
    # The pane must still hold the process that was started. tmux 3.8 names no
    # process once the terminal is closed: at every exit, and while a program
    # that closed it runs on. The command still tells most replacements apart.
    same == "1" && (isempty(pane_pid) || pane_pid == string(started)) ||
        throw(ProgramLost(target, :replaced))
    state = try
        _program_status(dead, status, signal)
    catch error
        error isa ArgumentError || rethrow()
        throw(CommandError(result, "program"))
    end
    rows = tryparse(Int, history)
    rows === nothing && throw(CommandError(result, "program"))
    (; status=state, history=rows, bytes=result.stdout)
end

# One tick: a hook-free marker, after a capture of the screen and the last
# `rows` rows of history when the caller wants the output that goes with the
# status.
function _program_read(program::Program, context; rows::Int=0)
    pane = getfield(program, :_pane)
    id = string(pane.id)
    marker = _screen_marker()
    args = String[]
    if rows > 0
        append!(args, ["capture-pane", "-p", "-J", "-S", string(-rows), "-t", id, ";"])
    end
    append!(args, ["run-shell", "-C", "-t", id, marker * _PROGRAM_FIELDS])
    max_output_bytes = _PROGRAM_READ_LIMIT
    result = try
        _operation_command(context, args...; check=false, max_output_bytes)
    catch error
        # A read changes nothing, so a deadline that passes during one is the
        # caller's whole deadline, not a command with uncertain effects.
        error isa DeadlineExceeded || rethrow()
        throw(DeadlineExceeded(context.budget, false, nothing))
    end
    _program_parse(result, marker, pane, getfield(program, :_pid))
end

function _program_sleep(delay, cancel)
    timer = Timer(delay)
    key = nothing
    try
        key = cancel === nothing ? nothing : _register_cancel(() -> close(timer), cancel)
        try
            wait(timer)
        catch error
            error isa EOFError || rethrow()
        end
    finally
        close(timer)
        key === nothing || _unregister_cancel(cancel, key)
    end
    nothing
end

_program_exited(read) = read.status !== nothing

# Read the pane's state every `interval` seconds until the program has exited.
function _program_wait(program::Program, context, interval)
    while true
        _program_exited(_program_read(program, context)) && return nothing
        remaining = _snapshot_remaining(context.started, context.budget)
        _program_sleep(min(interval, remaining), context.cancel)
    end
end

function _program_output(bytes)
    text = rstrip(decode_text(bytes; invalid=:replace), '\n')
    isempty(text) ? "" : text * "\n"
end

# The first read takes the rows that hold the tail at 80 bytes a row. Shorter
# rows, and blank rows at the end, which are not output, hold less: the read
# then goes further up, until the text is longer than the tail or the whole
# history was read. The size of a read follows the tail, not the history.
# `limit == 0` reads no rows: the status alone.
function _program_fetch(program::Program, context, interval, limit)
    rows = cld(limit, 80)
    while true
        _program_wait(program, context, interval)
        read = _program_read(program, context; rows)
        # No status in this read: wait for one again.
        _program_exited(read) || continue
        text = _program_output(read.bytes)
        if limit > 0 && ncodeunits(text) <= limit && rows < read.history
            rows = min(read.history, 2 * rows)
            continue
        end
        tail, dropped = _output_wait_tail(text, limit)
        return ProgramResult(read.status..., tail, dropped)
    end
end

function _program_byte_limit(max_bytes)
    valid = max_bytes isa Integer && !(max_bytes isa Bool)
    valid && 0 <= max_bytes <= _PROGRAM_TAIL_LIMIT ||
        throw(ArgumentError("max_bytes must be in 0:67108864"))
    Int(max_bytes)
end

_program_gone(result::CommandResult) =
    _screen_gone(decode_text(result.stderr; invalid=:replace)) !== nothing

# The release the registry states for `program-owned`, read before any command
# is sent, so a refused call creates no pane. A daemon below the library's own
# floor is refused as every other operation refuses it.
function _require_program_release(context)
    release = _checked_release(context)
    _require_supported(release)
    _require_release(release, PROGRAM_MINIMUM_TMUX, :start_program, "an owned program")
end

# Replace the placeholder with the program, record its command on the pane and
# return its process ID. One command line: the pane is retained before the
# program can exit, tmux draws no "Pane is dead" line into the program's output,
# and the process is named before tmux can collect it or anything can replace
# it. The name comes in a marker line, because a hook on these commands can
# write to their output.
function _program_launch(context, pane::PaneRef, launch)
    id = string(pane.id)
    retain = ["set-option", "-p", "-t", id, "remain-on-exit", "on", ";"]
    quiet = ["set-option", "-p", "-t", id, "remain-on-exit-format", "", ";"]
    respawn = ["respawn-pane", "-k", "-t", id, launch..., ";"]
    started = "#{pane_start_command}"
    record = ["set-option", "-p", "-F", "-t", id, _PROGRAM_OPTION, started, ";"]
    marker = _screen_marker()
    report = ["run-shell", "-C", "-t", id, marker * _PROGRAM_FIELDS]
    commands = [retain; quiet; respawn; record; report]
    result = _operation_command(context, commands...; check=false)
    fields = _program_fields(result, marker)
    pid = fields === nothing ? nothing : tryparse(Int, fields[5])
    pid !== nothing && pid > 1 || throw(CommandError(result, "start_program"))
    pid
end

# Remove the pane whose placeholder is called `name`, if tmux made one. The
# caller has no ID for it: the creation was cut short, or its reply could not be
# read. tmux checks the name again in the command that removes the pane.
function _program_abandon(server::Server, name)
    context = _operation_context(server)
    named = "#{m:*" * name * "*,#{pane_start_command}}"
    listed = _operation_command(
        context,
        "list-panes",
        "-a",
        "-f",
        named,
        "-F",
        "#{pane_id}";
        check=false,
    )
    listed.exitcode == 0 ||
        _program_gone(listed) ||
        throw(CommandError(listed, "start_program"))
    for id in unique(split(decode_text(listed.stdout; invalid=:replace), '\n'))
        occursin(r"^%[0-9]+$", id) || continue
        id, kill = String(id), "kill-pane -t " * id
        _operation_command(context, "if-shell", "-F", "-t", id, named, kill)
    end
    nothing
end

"""
    start_program(server, command; session=nothing, start_directory=nothing,
                  environment=(), timeout=5.0, cancel=nothing, strict=false)

Start the program `command` in a pane of its own and return its
[`Program`](@ref). `command` is an argv vector that no shell reads: each
element reaches the program as one argument, whatever spaces, `\$`, quotes or
trailing semicolon it holds, and a single element names the executable alone.
`start_directory` and `environment` apply to the program as they do in
[`new_session`](@ref).

With `session=nothing` the pane is the only pane of a new detached session.
With a `SessionRef` it is the only pane of a new detached window in that
session. Either way `close` on the program removes exactly that pane, and tmux
removes the window and the session with it only when the pane was the last
thing in them.

The daemon must be tmux 3.7 or later. An older one raises
`UnsupportedCapability` before tmux is asked for a pane, so nothing is created.

Arguments are checked before tmux is asked for anything, so an invalid
`command` or `environment` raises `ArgumentError` and creates no pane. When
the start fails, is cancelled or passes its deadline after the pane exists, the
pane is removed and the failure is raised; a cleanup failure joins it in a
`CompositeException`. The removal has a budget of its own.

A program that cannot be executed counts as a program that exited at once, and
its [`ProgramResult`](@ref) says so.

versionadded: 0.1.2
"""
function start_program(
    server::Server,
    command;
    session::Union{Nothing,SessionRef}=nothing,
    start_directory=nothing,
    environment=(),
    kwargs...,
)
    command isa AbstractVector{<:AbstractString} ||
        throw(ArgumentError("command must be an argv vector"))
    launch = _creation_args(command, nothing, start_directory, environment)
    name = "libtmux-program-" * first(replace(string(uuid4()), "-" => ""), 16)
    placeholder = _creation_args(_program_placeholder(name), nothing, nothing)
    template = _format_template(["pid", "start_time", "socket_path", "pane_id"])
    context = _operation_context(server; kwargs...)
    _require_program_release(context)
    if session === nothing
        args = ["new-session", "-d", "-P", "-F", template, "-s", name]
        expected = nothing
    else
        context = _target_context(server, session; kwargs...)
        args = ["new-window", "-d", "-P", "-F", template, "-t", string(session.id) * ":"]
        expected = session.server
    end
    program = nothing
    try
        created = _operation_command(context, args..., placeholder...)
        pane = _creation_reference(PaneRef, created; expected)
        program = Program(server, pane, 0, ReentrantLock(), false)
        setfield!(program, :_pid, _program_launch(context, pane, launch))
        return program
    catch error
        try
            program === nothing ? _program_abandon(server, name) : close(program)
        catch cleanup
            throw(CompositeException([error, cleanup]))
        end
        rethrow()
    end
end

"""
    wait(program::Program; timeout=5.0, interval=0.05, cancel=nothing)

Block until `program` has exited, reading the pane's state every `interval`
seconds, and return `nothing`. The exit of `program` itself counts:
descendants that outlive it, and still hold the pane's terminal, do not delay
the call.

`timeout` is one deadline for the whole wait and raises `DeadlineExceeded`;
`cancel` is a [`CancellationToken`](@ref). Neither ends the program: it keeps
running, and a later `wait` or `fetch` can observe it. A pane that something
else removed, or a server that is gone, raises [`ProgramLost`](@ref), and a
pane from an earlier generation of the server raises `StaleReference`.

versionadded: 0.1.2
"""
function Base.wait(program::Program; timeout::Real=5.0, interval::Real=0.05, cancel=nothing)
    delay, budget = _screen_interval(interval, timeout)
    _program_open(program)
    context = _operation_context(getfield(program, :_server); timeout=budget, cancel)
    _program_wait(program, context, delay)
end

"""
    fetch(program::Program; max_bytes=65536, timeout=5.0, interval=0.05,
          cancel=nothing)

Wait for `program` as `wait` does, then return its [`ProgramResult`](@ref): the
exit status or signal, and the tail of at most `max_bytes` bytes of what the
pane held. The status and the output come from one read. The pane stays, so
`fetch` can be called again, with another `max_bytes` if needed, until the
program is closed.

The read follows `max_bytes`, which is in `0:67108864`, and not the size of the
pane's history: it takes the screen and the last rows of history, and goes
further up only while their text is shorter than the tail. A read that returns
more than 136 MiB raises `OutputLimitExceeded`. `max_bytes=0` reads the status
alone, so the status can be read whatever the pane holds.

versionadded: 0.1.2
"""
function Base.fetch(
    program::Program;
    max_bytes=65536,
    timeout::Real=5.0,
    interval::Real=0.05,
    cancel=nothing,
)
    limit = _program_byte_limit(max_bytes)
    delay, budget = _screen_interval(interval, timeout)
    _program_open(program)
    context = _operation_context(getfield(program, :_server); timeout=budget, cancel)
    _program_fetch(program, context, delay, limit)
end

"""
    kill(program::Program, signum=Base.SIGTERM; timeout=5.0, cancel=nothing)

Send the signal `signum` to `program` and return `nothing`. In one command line,
the tmux server checks that the pane still holds the process
[`start_program`](@ref) recorded and that it has not collected its exit, and
then signals that one process, also when the program has closed the pane's
terminal. `signum` is a number on the server's host. A pane that holds another
process raises [`ProgramLost`](@ref) and nothing is signalled. A program that
has already exited is left alone. A signal the server may not send, as to a
program that runs as another user, raises `CommandError`.

The call does not wait for the signal to act: use `wait` or `fetch` afterwards,
which report the signal when it ended the program. A program that handles
`signum` and keeps running is still running, and descendants get no signal.

Two gaps stay open. The server sends the signal through a shell, so a program
that exits between the check and the signal leaves an ID that another process
could take in that moment. And tmux 3.8 names no process once the terminal is
closed: when something else runs the very same command again in the pane and
that run closes the terminal, the check passes, and the signal goes to the
recorded ID, which another process may have by then.

versionadded: 0.1.2
"""
function Base.kill(
    program::Program,
    signum::Integer=Base.SIGTERM;
    timeout::Real=5.0,
    cancel=nothing,
)
    !(signum isa Bool) && 1 <= signum <= 64 ||
        throw(ArgumentError("signal must be in 1:64"))
    _program_open(program)
    context = _operation_context(getfield(program, :_server); timeout, cancel)
    pane, started = getfield(program, :_pane), getfield(program, :_pid)
    id, held = string(pane.id), _program_held(pane, started)
    marker = _screen_marker()
    send = "kill -$(Int(signum)) $started"
    args = ["if-shell", "-F", "-t", id, held, "run-shell '$send'", ";"]
    append!(args, ["run-shell", "-C", "-t", id, marker * _PROGRAM_FIELDS])
    result = _operation_command(context, args...; check=false)
    read = _program_parse(result, marker, pane, started)
    # tmux prints the command of a job that failed. The program can also have
    # exited since the check, and then there was nothing left to signal.
    refused = occursin("'$send' returned", decode_text(result.stdout; invalid=:replace))
    refused && !_program_exited(read) && throw(CommandError(result, "kill"))
    nothing
end

# End a program whose caller never got a handle to it, also one that ignores
# the hangup of its terminal: SIGTERM, and SIGKILL when it runs on.
function _program_end(program::Program)
    for signum in (Base.SIGTERM, Base.SIGKILL)
        try
            kill(program, signum)
            return wait(program; timeout=2)
        catch error
            error isa Union{ProgramLost,StaleReference} && return nothing
            signum == Base.SIGTERM && error isa DeadlineExceeded || rethrow()
        end
    end
end

"""
    close(program::Program; timeout=5.0, cancel=nothing)

Remove the program's pane and return `nothing`. tmux hangs up the pane's
terminal, which ends a program that is still running unless it ignores the
hangup; send `kill(program, Base.SIGKILL)` first to such a program. Nothing
else is removed: the window and session go only when this pane was the last
one in them. Closing twice is harmless, and so is closing after the pane or the
server is already gone.

versionadded: 0.1.2
"""
function Base.close(program::Program; timeout::Real=5.0, cancel=nothing)
    lock(getfield(program, :_lock)) do
        getfield(program, :_closed) && return nothing
        pane = getfield(program, :_pane)
        result = try
            context = _target_context(getfield(program, :_server), pane; timeout, cancel)
            _operation_command(context, "kill-pane", "-t", string(pane.id); check=false)
        catch error
            # Another generation of the server never held this pane, and a
            # server that is gone holds nothing.
            error isa StaleReference ||
                (error isa CommandError && _program_gone(error.result)) ||
                rethrow()
            nothing
        end
        result === nothing ||
            (result.exitcode == 0 && result.termsignal == 0) ||
            _program_gone(result) ||
            throw(CommandError(result, "close"))
        setfield!(program, :_closed, true)
        nothing
    end
end

"""
    with_program(f, server, command; kwargs...)

Start `command` as [`start_program`](@ref) does, call `f(program)` and return
its value, removing the program's pane on the way out whether `f` returned or
raised. When both `f` and the removal fail, a `CompositeException` holds both
failures.

# Examples

The program stays until its output is on the screen, so no output is lost:

```julia
using LibTmux

with_server() do server
    question = ["sh", "-c", "echo ready; read -r answer; exit 3"]
    with_program(server, question) do program
        wait_for_text(server, program.pane, "ready"; baseline=true)
        send_keys(server, program.pane, "Enter")
        result = fetch(program)
        (result.exitcode, result.output)
    end
end
```

versionadded: 0.1.2
"""
function with_program(f, server::Server, command; kwargs...)
    program = start_program(server, command; kwargs...)
    primary = nothing
    try
        f(program)
    catch error
        primary = error
        rethrow()
    finally
        try
            close(program)
        catch cleanup
            primary === nothing ? throw(cleanup) :
            throw(CompositeException([primary, cleanup]))
        end
    end
end

"""
    run_program(server, command; session=nothing, start_directory=nothing,
                environment=(), max_bytes=65536, interval=0.05, timeout=5.0,
                cancel=nothing)

Run `command` to its end and return its [`ProgramResult`](@ref). The call
starts the program as [`start_program`](@ref) does, waits for it to exit, reads
its status and the tail of its output as `fetch` does, and removes its pane.
`max_bytes=0` reads the status alone.

`timeout` is one deadline for the start, the wait and the read. When it
passes, or `cancel` fires, the program is ended, its pane is removed, and
`DeadlineExceeded` or `RequestCancelled` is raised. The program gets `SIGTERM`,
and `SIGKILL` when it still runs two seconds later; its descendants get only the
hangup of the terminal. This cleanup has its own budget, so it still runs after
the deadline, and a failure of it joins the first one in a `CompositeException`.
A deadline that passes within the start removes the pane alone.

# Examples

The exit status is exact, however fast the program exits:

```julia
using LibTmux

with_server() do server
    run_program(server, ["sh", "-c", "exit 7"]).exitcode
end
```

versionadded: 0.1.2
"""
function run_program(
    server::Server,
    command;
    session::Union{Nothing,SessionRef}=nothing,
    start_directory=nothing,
    environment=(),
    max_bytes=65536,
    interval::Real=0.05,
    timeout::Real=5.0,
    cancel=nothing,
)
    limit = _program_byte_limit(max_bytes)
    delay, budget = _screen_interval(interval, timeout)
    started = time_ns()
    with_program(
        server,
        command;
        session,
        start_directory,
        environment,
        timeout=budget,
        cancel,
    ) do program
        context = (; server, budget, started, cancel, checked=Ref{Any}(nothing))
        try
            _program_fetch(program, context, delay, limit)
        catch error
            try
                _program_end(program)
            catch cleanup
                throw(CompositeException([error, cleanup]))
            end
            rethrow()
        end
    end
end
