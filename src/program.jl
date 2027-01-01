# Owned programs: a literal argv in a pane this package creates and keeps until
# the program's exit has been read. The pane starts with a placeholder so that
# `remain-on-exit` is set before the program can exit; `respawn-pane -k` then
# replaces the placeholder with the program.

# The placeholder needs only the shell the package already relies on. It waits
# on the pane's terminal and prints nothing. `mark` is an argument it ignores,
# by which a start that never learned the pane's ID finds the pane again.
_program_placeholder(mark) = ["/bin/sh", "-c", "read -r hold", mark]
# True in tmux for a pane that was started with exactly that command, in which tmux
# quotes the third word. A user's hook can open a pane whose command repeats the
# session's name or this command, and that pane is the user's.
_program_waiting(mark) = "#{m:/bin/sh -c ?read -r hold? $mark,#{pane_start_command}}"
_program_random() = "libtmux-program-" * first(replace(string(uuid4()), "-" => ""), 16)
# The pane keeps the process and the command it was started with in an option of
# its own, set right after the start, when tmux still names the process. tmux
# compares the command, so the command itself is never read back.
const _PROGRAM_OPTION = "@libtmux-program"
const _PROGRAM_RECORD = "#{pane_pid} #{pane_start_command}"

# What tmux reports on a pane. From 3.7 it stops a format after 100 ms and prints
# what it has by then. The closing `|` is a format too, so it is missing from
# every line that was cut off.
const _PROGRAM_FIELDS =
    "#{q:pane_id}/#{q:pane_dead}/#{q:pane_dead_status}/#{q:pane_dead_signal}/" *
    "#{q:pane_pid}/#{?pane_tty,1,0}/#{q:pid}/#{q:start_time}/#{q:history_size}/" *
    "#{q:pane_pipe}/#{s/ .*//:$_PROGRAM_OPTION}/"
# The last field: 1 when the record names the command that the pane has now.
const _PROGRAM_SAME = "#{==:#{$_PROGRAM_OPTION},#{s/ .*//:$_PROGRAM_OPTION} #{pane_start_command}}"

# True in tmux while `pane` holds the process `started`, or what it left. tmux
# 3.8 names no process once the terminal is closed, which is no evidence against
# `started`. A pane without a terminal name was emptied (tmux 3.8a and later).
# With `running`, tmux must not have collected the process either.
function _program_held(pane::PaneRef, started; running::Bool)
    exit = running ? "#{pane_dead_status}#{pane_dead_signal}" : ""
    now =
        "#{pane_id}/#{pid}:#{start_time}/$exit/" *
        "#{?pane_pid,#{pane_pid},$started}/#{?pane_tty,1,0}/#{$_PROGRAM_OPTION}"
    then = "$(string(pane.id))/$(pane.server.generation)//$started/1/$started"
    "#{==:$now,$then #{pane_start_command}}"
end

# The tmux command that sends `signum` to the process `started` on the server's
# host, if that process is still a child of the tmux server, and answers `sent`,
# `refused` or `gone`. A program is a child until tmux has collected it, and only
# then can its ID pass to another process. Not every Linux has a `ps` that takes
# `-p`.
#
# tmux takes only the exit status of a job of `if-shell`. Through tmux 3.7c, a job
# of `run-shell` that prints or fails after its client has gone ends the whole
# server, and a caller that gives up ends the client. tmux can also cut off a job
# and then runs an empty one, which succeeds: so a job fails to say that its check
# holds, and nothing but the check makes it fail.
function _program_job(pane::PaneRef, started, signum, marker)
    server = first(split(pane.server.generation, ':'))
    status = "sed -n \"s/^PPid:[^0-9]*//p\" /proc/$started/status"
    parent = "p=\$(ps -o ppid= -p $started || $status); [ \${p:-0}"
    answer(check, word, otherwise) =
        "if-shell 's=0; trap \"exit \\\$s\" 0; $check && s=1' " *
        "{ $otherwise } { display-message -p -l $marker$word }"
    gone = answer("$parent -ne $server ]", "gone", "display-message -p -l $(marker)none")
    refused = answer("$parent -eq $server ]", "refused", gone)
    answer("$parent -eq $server ] && kill -$signum $started", "sent", refused)
end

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
an argv of two or more elements and `126` or `127` for one element.

`output` is the text the pane still held when the program exited: its history
and screen, with wrapped lines joined, invalid UTF-8 replaced and the blank
rows below the last line removed. It is cut to a tail of at most `max_bytes`
bytes. `dropped_bytes` is zero when `output` is all the pane held. Otherwise it
is at least one, and counts the bytes cut from the rows that were read for the
tail; the rows above those are not read and not counted. With `max_bytes=0`
nothing is read, so `output` is empty and `dropped_bytes` is zero whatever the
pane holds. Lines that left the pane's `history-limit` are gone and are not
counted, and neither are the rows that the alternate screen hides when the
program exits while it shows that screen, or the rows below the cursor that tmux
deletes when the window gets lower. `output` is what the pane shows, so it
also holds what something else wrote there: a descendant that outlives the
program, a user's `after-capture-pane` hook that prints or fails, and on tmux 3.8
itself another client that emptied the pane with `respawn-pane -k -E` while the
program ran.

So no result says that `output` is complete. Its end can be missing when the
program exits right after writing, because tmux can close the pane's terminal
before it has read all the program wrote, which was seen on tmux 3.7, 3.7c and
3.8, and when a descendant still writes, because the result does not wait for it.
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
way out, removes it, and only while it holds the program.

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

- `:replaced`: the pane no longer holds the process [`start_program`](@ref)
  started, because something else ran `respawn-pane` on it. The pane holds
  another process, or none when it was emptied, and tmux has dropped the
  program's status.
- `:pane_gone`: something else removed the pane.
- `:server_gone`: no server answers at the endpoint.

The call acted on nothing: it reports no status and signals no process.
`close` on the program still returns normally, and after `:replaced` it
leaves the pane and what runs in it alone.

`start_program` records the process ID and the command tmux gives for the pane,
and every read and the removal compare both. tmux 3.8 names no process once the
pane's terminal is closed, so there one replacement is not told apart: a run of
the very same command, as `respawn-pane -k` without a command starts, that has
exited before the next call. `fetch` then reports the status of that run, and
`close` removes the pane. A pane that is emptied while the program runs hangs the
program up: tmux 3.8 itself still reports that signal, and `close` removes an
emptied pane there; from 3.8a tmux reports nothing, which is `:replaced`.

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
        print(io, "the pane was respawned and no longer holds it")
    else
        print(io, "the pane no longer exists")
    end
end

"""
    ProgramCleanupError

Raised by [`with_program`](@ref) and [`run_program`](@ref) when the block
returned and the program's pane could not be removed. `value` is what the block
returned, which for `run_program` is the [`ProgramResult`](@ref), and `cause` is
the failure of the removal. The pane may still exist.

versionadded: 0.1.2
"""
struct ProgramCleanupError <: LibTmuxError
    value::Any
    cause::Exception
end

Base.showerror(io::IO, e::ProgramCleanupError) = print(
    io,
    "the block returned, and its value is kept in this error, but the program's ",
    "pane could not be removed: ",
    sprint(showerror, e.cause),
)

function _program_signal_number(text::AbstractString)
    number = tryparse(Int, text)
    number === nothing || return number > 0 ? number : nothing
    name = uppercase(text)
    startswith(name, "SIG") && (name = name[4:end])
    findfirst(==(name), _PROGRAM_SIGNALS)
end

# `nothing` while the program runs, else `(exitcode, termsignal)`. tmux has the
# status once it has collected the program, and calls the pane dead once it has
# also closed the terminal, so a dead pane holds one of the two.
function _program_status(
    dead::AbstractString,
    status::AbstractString,
    signal::AbstractString,
)
    dead in ("0", "1") || throw(ArgumentError("unreadable pane state"))
    dead == "0" && isempty(status) && isempty(signal) && return nothing
    if !isempty(signal)
        number = _program_signal_number(signal)
        number === nothing && throw(ArgumentError("unreadable signal"))
        return (nothing, number)
    end
    code = tryparse(Int, status)
    code === nothing && throw(ArgumentError("unreadable exit status"))
    (code, nothing)
end

# The fields of the marker line in `result`, `:cut` when tmux did not finish it,
# or `nothing` without one. Only the command's own marker line counts: the fence
# in front of it prints its own `unknown command:` line, and neither pane output
# nor a hook can forge a random marker. No field holds a `/`: each is a number, a
# pane ID or a signal name.
function _program_fields(result::CommandResult, marker::AbstractString)
    prefix = "unknown command: " * marker
    fields = nothing
    for line in _stderr_lines(result)
        startswith(line, prefix) || continue
        parts = split(line[(ncodeunits(prefix)+1):end], '/')
        fields = length(parts) == 12 && endswith(last(parts), "|") ? parts : :cut
    end
    fields
end

# Run `args`, then have tmux report on `pane` in a marker line. That line is the
# receipt for the commands before it: a user's hook that fails changes the exit
# status of the command line, and not what was done.
function _program_command(
    context,
    pane,
    args;
    marker=_screen_marker(),
    state=_PROGRAM_SAME,
    kwargs...,
)
    report = _program_report(string(pane.id), marker, state)
    line = isempty(args) ? report : vcat(args, [";"], report)
    result = _operation_command(context, line...; check=false, kwargs...)
    result, _program_fields(result, marker)
end
_program_report(id, marker, state=_PROGRAM_SAME) =
    ["run-shell", "-C", "-t", id, marker * _PROGRAM_FIELDS * state * "#{l:|}"]

# Read one answer from `fields` for the program that started as process
# `started` in `pane`. An answer that was cut off is `nothing`.
function _program_parse(
    result::CommandResult,
    fields,
    pane::PaneRef,
    started::Int,
    command="program",
)
    fields === :cut && return nothing
    target = string(pane.id)
    if fields === nothing
        # No answer: a capture of a pane that is gone stops the command line
        # before the marker, and a server that is gone runs nothing.
        gone = _screen_gone(decode_text(result.stderr; invalid=:replace))
        gone === nothing && throw(CommandError(result, command))
        throw(ProgramLost(target, gone === :server_exited ? :server_gone : :pane_gone))
    end
    id, dead, status, signal, pane_pid, tty, pid, start_time = fields[1:8]
    history, pipe, recorded, same = fields[9:12]
    pid * ":" * start_time == pane.server.generation || throw(StaleReference(target))
    # With the pane gone tmux answers for the pane of an attached client, or
    # with empty fields when no client is attached.
    id == target || throw(ProgramLost(target, :pane_gone))
    # The pane must still hold the process that was started. tmux 3.8 names no
    # process once the terminal is closed: at every exit, and while a program
    # that closed it runs on. The command still tells most replacements apart,
    # and a pane without a terminal name was emptied (tmux 3.8a and later).
    expected = string(started)
    held =
        same == "1|" &&
        recorded == expected &&
        tty == "1" &&
        (isempty(pane_pid) || pane_pid == expected)
    held || throw(ProgramLost(target, :replaced))
    state = try
        _program_status(dead, status, signal)
    catch error
        error isa ArgumentError || rethrow()
        throw(CommandError(result, command))
    end
    rows = tryparse(Int, history)
    rows === nothing && throw(CommandError(result, command))
    named, closed = !isempty(pane_pid), dead == "1"
    (; status=state, closed, named, piped=pipe == "1", history=rows, bytes=result.stdout)
end

# A read changes nothing, so a deadline that passes during one is the caller's
# whole deadline, not a command with uncertain effects.
function _program_reading(f, context)
    try
        f()
    catch error
        error isa DeadlineExceeded || rethrow()
        throw(DeadlineExceeded(context.budget, false, nothing))
    end
end

# One tick: tmux's report on the pane, after a capture of the screen and the
# last `rows` rows of history when the caller wants the output that goes with the
# status.
function _program_read(program::Program, context; rows::Int=0)
    pane, started = getfield(program, :_pane), getfield(program, :_pid)
    capture = ["capture-pane", "-p", "-J", "-S", string(-rows), "-t", string(pane.id)]
    rows > 0 || empty!(capture)
    max_output_bytes = _PROGRAM_READ_LIMIT
    while true
        result, fields = _program_reading(context) do
            _program_command(context, pane, capture; max_output_bytes)
        end
        read = _program_parse(result, fields, pane, started)
        read === nothing || return read
    end
end

# Have the tmux server send `signum` to the program, and say what came of it:
# `:sent`, `:refused`, or `:exited` when there was nothing left to signal. The
# answer comes from the job that sends it, because tmux can also cut off the
# check in front of the job, and then sends nothing. It can cut off the job that
# sends and not the next one, so a refusal counts when it comes twice.
function _program_signal(program::Program, context, signum)
    pane, started = getfield(program, :_pane), getfield(program, :_pid)
    id, held = string(pane.id), _program_held(pane, started; running=true)
    refused = false
    while true
        marker = _screen_marker()
        args = ["if-shell", "-F", "-t", id, held]
        push!(args, _program_job(pane, started, signum, marker))
        result, fields = _program_command(context, pane, args; marker)
        said = split(decode_text(result.stdout; invalid=:replace), '\n')
        marker * "sent" in said && return (:sent, result)
        read = _program_parse(result, fields, pane, started, "kill")
        read === nothing && continue
        read.status === nothing || return (:exited, result)
        marker * "gone" in said && throw(ProgramLost(id, :replaced))
        marker * "refused" in said || continue
        refused && return (:refused, result)
        refused = true
    end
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

# Read the pane's state every `interval` seconds until the program has exited and
# tmux has closed its terminal, which it does after it has read the last output.
# A descendant that holds the terminal can keep tmux from closing it for good when
# bytes are left at the exit, so the status counts without that after a second, or
# after half of the time that is left when that is less. tmux also keeps it open
# until the command of a user's pipe has read everything, and a pane that is
# removed before that loses the rest. So a pipe gets all the time but a part for
# the read of the output.
#
# From 3.8 tmux shows the same for a program that closed its terminal and for a
# pane that lost its process and its status to a failed respawn, or on 3.8 itself
# to an emptied pane. There the server's host is asked, at most once a second,
# whether the program is still there.
function _program_wait(program::Program, context, interval)
    asked, closing, draining = UInt64(0), nothing, nothing
    while true
        read = _program_read(program, context)
        read.closed && return nothing
        remaining = _snapshot_remaining(context.started, context.budget)
        if read.status !== nothing
            if closing === nothing
                closing = time() + min(1, remaining / 2)
                draining = time() + remaining - min(5, remaining / 4)
            end
            time() < (read.piped ? draining : closing) || return nothing
        elseif !read.named && time_ns() - asked > 1_000_000_000
            _program_reading(() -> _program_signal(program, context, 0), context)
            asked = time_ns()
            remaining = _snapshot_remaining(context.started, context.budget)
        end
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
    _program_wait(program, context, interval)
    while true
        read = _program_read(program, context; rows)
        if read.status === nothing
            # Something respawned the pane, and its process may end the same way.
            _program_wait(program, context, interval)
            continue
        end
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

# The release the registry states for `program-owned`. It is checked before any
# command is sent, and again for the daemon that the creation reaches, so a
# refused call creates no pane. A daemon below the library's own floor is refused
# as every other operation refuses it.
function _require_program_release(release)
    _require_supported(release)
    _require_release(release, PROGRAM_MINIMUM_TMUX, :start_program, "an owned program")
end

# Replace the placeholder with the mark `mark` by the program and record the program
# on the pane, in one command line: the pane is retained before the program can exit,
# tmux draws no "Pane is dead" line into the program's output, and no hook runs
# from the check of the placeholder to the record, which names the process before
# tmux can collect it or anything can replace it. tmux drops the rest of the line
# when `if-shell` picks a command that it does not know, and prints that command.
const _PROGRAM_TAKEN = "'something else respawned the new pane'"
_program_launch_args(id, mark, launch) = vcat(
    ["set-option", "-p", "-t", id, "remain-on-exit", "on", ";"],
    ["set-option", "-p", "-t", id, "remain-on-exit-format", "", ";"],
    ["if-shell", "-F", "-t", id, _program_waiting(mark), "", _PROGRAM_TAKEN, ";"],
    ["respawn-pane", "-k", "-t", id],
    launch,
    [";", "set-option", "-p", "-F", "-t", id, _PROGRAM_OPTION, _PROGRAM_RECORD],
)

# tmux can cut the record off after the process ID. It is completed while `check`
# holds, with the process ID that it has.
const _PROGRAM_CUT = "#{m/r:^[0-9]+ *\$,#{$_PROGRAM_OPTION}}"
function _program_completion(id, check)
    whole = "#{s/ .*//:$_PROGRAM_OPTION} #{pane_start_command}"
    ["if-shell", "-F", "-t", id, check, "set-option -p -F -t $id $_PROGRAM_OPTION '$whole'"]
end
# True in tmux for a record that was cut off while the pane still holds its process.
const _PROGRAM_UNFINISHED = "#{&&:$_PROGRAM_CUT,#{==:#{pane_pid},#{s/ .*//:$_PROGRAM_OPTION}}}"
const _PROGRAM_LAUNCHED = "#{?$_PROGRAM_UNFINISHED,cut,$_PROGRAM_SAME}"

# Start the program in `pane` and return its process ID.
function _program_launch(context, pane::PaneRef, mark, launch)
    id, state = string(pane.id), _PROGRAM_LAUNCHED
    args = _program_launch_args(id, mark, launch)
    result, fields = _program_command(context, pane, args; state)
    while fields === :cut || (fields isa AbstractVector && last(fields) == "cut|")
        # The program has started: only its record and the report are completed.
        args = _program_completion(id, _PROGRAM_UNFINISHED)
        result, fields = _program_command(context, pane, args; state)
    end
    pid = _program_recorded(fields)
    pid === nothing && throw(CommandError(result, "start_program"))
    pid
end

# The process the pane was recorded with, if the record still describes it.
function _program_recorded(fields)
    fields isa AbstractVector && last(fields) == "1|" || return nothing
    pid = tryparse(Int, fields[11])
    pid === nothing || pid <= 1 ? nothing : pid
end

# Remove the pane whose placeholder has the mark `mark`, if tmux made one. The
# caller has no ID for it: the creation was cut short, or its reply could not be
# read. tmux checks the command again when it removes the pane, and the list is read
# until no pane has it.
function _program_abandon(server::Server, mark)
    context = _operation_context(server)
    waiting = _program_waiting(mark)
    while true
        marker = _screen_marker()
        row = marker * waiting * "#{pane_id}#{l:|}"
        listed = _operation_command(context, "list-panes", "-a", "-F", row; check=false)
        lines = split(decode_text(listed.stdout; invalid=:replace), '\n')
        rows = [chopprefix(line, marker) for line in lines if startswith(line, marker)]
        isempty(rows) &&
            listed.exitcode != 0 &&
            !_program_gone(listed) &&
            throw(CommandError(listed, "start_program"))
        found = unique(filter(startswith("1%"), rows))
        isempty(found) && all(endswith("|"), rows) && return nothing
        for row in filter(endswith("|"), found)
            id = String(row[2:(end-1)])
            removal = ["if-shell", "-F", "-t", id, waiting, "kill-pane -t " * id]
            _operation_command(context, removal...; check=false)
        end
    end
end

# Look for the pane `id` and list nothing. Without the pane this fails and ends the
# command line before the report. The report does not tell: tmux 3.7 still gives one
# for a pane that has left every session, while a user's hook holds up its end.
_program_lookup(id) = [";", "list-panes", "-t", id, "-f", "0"]

# End and remove what a start that failed left in the pane of `program`. The
# client may have been cut off before it could report the process, so the pane is
# asked. A pane that still holds the placeholder goes at once, and so does one in
# which tmux could start nothing; the rest of an unfinished command line then finds
# no pane to start the program in. What something else has started in the pane by now
# stays.
function _program_undo(program::Program, mark)
    pane = getfield(program, :_pane)
    context = _operation_context(getfield(program, :_server))
    id = string(pane.id)
    record = "#{$_PROGRAM_OPTION}"
    # After a fork that failed, tmux 3.7 gives the process ID -1 and 3.8 none.
    empty = "#{pane_dead_status}#{pane_dead_signal}#{s/-1//:pane_pid}$record"
    here = "#{==:#{pane_id}/#{pid}:#{start_time},$id/$(pane.server.generation)}"
    unused = "#{&&:$here,#{||:$(_program_waiting(mark)),#{==:$empty,}}}"
    cut = "#{&&:$here,$_PROGRAM_CUT}"
    args = ["if-shell", "-F", "-t", id, unused, "kill-pane -t $id", ";"]
    append!(args, _program_completion(id, cut), _program_lookup(id))
    # A check that tmux cuts off does nothing, so the line is sent until neither
    # holds.
    state = "#{?$unused,unused,#{?$cut,cut,$_PROGRAM_SAME}}"
    fields = :cut
    while true
        _, fields = _program_command(context, pane, args; state)
        fields === :cut && continue
        fields isa AbstractVector && last(fields) in ("unused|", "cut|") || break
    end
    pid = _program_recorded(fields)
    try
        if pid !== nothing
            setfield!(program, :_pid, pid)
            _program_end(program)
        end
    finally
        close(program)
    end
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
`command` or `environment`, or a command line above 14 KiB, raises
`ArgumentError` and creates no pane. When the start fails, is cancelled or
passes its deadline after the pane exists, a program that was already started is
ended as [`run_program`](@ref) ends one, the pane is removed and the failure is
raised; a cleanup failure joins it in a `CompositeException`. The cleanup has a
budget of its own. When something else respawned the new pane first, the start
fails with a `CommandError`, and that pane and its process stay.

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
    # A user's hook can copy the session's name, so the mark is another one.
    name, mark = _program_random(), _program_random()
    # A pane ID has at most ten digits.
    longest = "%" * "9"^10
    report = _program_report(longest, _screen_marker(), _PROGRAM_LAUNCHED)
    _check_command_length(
        server,
        vcat(_program_launch_args(longest, mark, launch), [";"], report),
    )
    placeholder = _creation_args(_program_placeholder(mark), nothing, nothing)
    template = _format_template(["pid", "start_time", "socket_path", "pane_id"])
    context = _operation_context(server; kwargs...)
    _require_program_release(_checked_release(context))
    if session === nothing
        args = ["new-session", "-d", "-P", "-F", template, "-s", name]
        expected = nothing
    else
        _require_target(context, session)
        args = ["new-window", "-d", "-P", "-F", template, "-t", string(session.id) * ":"]
        expected = session.server
    end
    program = nothing
    try
        _version_guard = _require_program_release
        created = _operation_command(context, args..., placeholder...; _version_guard)
        pane = _creation_reference(PaneRef, created; expected)
        program = Program(server, pane, 0, ReentrantLock(), false)
        setfield!(program, :_pid, _program_launch(context, pane, mark, launch))
        return program
    catch error
        try
            program === nothing ? _program_abandon(server, mark) :
            _program_undo(program, mark)
        catch cleanup
            throw(CompositeException([error, cleanup]))
        end
        rethrow()
    end
end

"""
    wait(program::Program; timeout=5.0, interval=0.05, cancel=nothing)

Block until `program` has exited, reading the pane's state every `interval`
seconds, and return `nothing`. The exit of `program` itself counts. Descendants
that outlive it and still hold the pane's terminal delay the call by about a
second at most. A pipe on the pane, as [`pipe_pane`](@ref) opens, delays it until
its command has read all output, or until shortly before the deadline.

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

Send the signal `signum` to `program` and return `nothing` once it was sent. The
tmux server checks that the pane still holds the process [`start_program`](@ref)
recorded and that it has not collected its exit. A shell job on the server's
host then checks that the process is still a child of the server, and signals
that one process, also when the program has closed the pane's terminal. `signum`
is a number on the server's host. A pane that holds another process raises
[`ProgramLost`](@ref) and nothing is signalled. A program that has already
exited is left alone. A signal the server may not send, as to a program that
runs as another user, raises `CommandError`.

The call does not wait for the signal to act: use `wait` or `fetch` afterwards,
which report the signal when it ended the program. A program that handles
`signum` and keeps running is still running, and descendants get no signal.

One gap stays open. The signal goes to a process ID, so it reaches another
process when the program has exited and its ID has since passed to another pane
or job of the same server. This needs an exit between the check and the signal,
or from tmux 3.8 a pane that something else respawned with the same command
after the exit, or on 3.8 itself emptied after it.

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
    outcome, result = _program_signal(program, context, Int(signum))
    outcome === :refused && throw(CommandError(result, "kill"))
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

# Remove the program's pane, and return once tmux reports that it is gone or that
# it holds something else, which stays. tmux checks that in the command that removes
# the pane. Whether a hook on the removal failed does not matter.
function _program_remove(program::Program, context)
    pane, started = getfield(program, :_pane), getfield(program, :_pid)
    id, own = string(pane.id), _program_held(pane, started; running=false)
    args = ["if-shell", "-F", "-t", id, own, "kill-pane -t $id"]
    append!(args, _program_lookup(id))
    while true
        result, fields = _program_command(context, pane, args)
        try
            _program_parse(result, fields, pane, started, "close")
        catch error
            # Another generation of the server never held this pane, and a
            # server that is gone holds nothing.
            error isa Union{ProgramLost,StaleReference} || rethrow()
            return nothing
        end
    end
end

"""
    close(program::Program; timeout=5.0, cancel=nothing)

Remove the program's pane and return `nothing`. tmux hangs up the pane's
terminal, which ends a program that is still running unless it ignores the
hangup; send `kill(program, Base.SIGKILL)` first to such a program. Nothing
else is removed: the window and session go only when this pane was the last
one in them. A pane that no longer holds the program stays, with what something
else started in it; [`ProgramLost`](@ref) says how that is told. Output that the
command of a pipe on the pane has not read by then is lost. Closing twice is
harmless, and so is closing after the pane or the server is already gone. The
call returns once the pane is gone, also when a user's `after-kill-pane` hook
fails.

versionadded: 0.1.2
"""
function Base.close(program::Program; timeout::Real=5.0, cancel=nothing)
    lock(getfield(program, :_lock)) do
        getfield(program, :_closed) && return nothing
        context = _operation_context(getfield(program, :_server); timeout, cancel)
        _program_remove(program, context)
        setfield!(program, :_closed, true)
        nothing
    end
end

"""
    with_program(f, server, command; kwargs...)

Start `command` as [`start_program`](@ref) does, call `f(program)` and return
its value, removing the program's pane on the way out, as `close` does, whether
`f` returned or raised. When only the removal fails, a
[`ProgramCleanupError`](@ref) holds the value of `f`. When `f` fails as well, a
`CompositeException` holds both failures.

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
    primary = value = nothing
    try
        value = f(program)
    catch error
        primary = error
        rethrow()
    finally
        try
            close(program)
        catch cleanup
            throw(
                primary === nothing ? ProgramCleanupError(value, cleanup) :
                CompositeException([primary, cleanup]),
            )
        end
    end
end

"""
    run_program(server, command; session=nothing, start_directory=nothing,
                environment=(), max_bytes=65536, interval=0.05, timeout=5.0,
                cancel=nothing)

Run `command` to its end and return its [`ProgramResult`](@ref). The call
starts the program as [`start_program`](@ref) does, waits for it to exit, reads
its status and the tail of its output as `fetch` does, and removes its pane as
`close` does. `max_bytes=0` reads the status alone.

`timeout` is one deadline for the start, the wait and the read. When it
passes, or `cancel` fires, also within the start, the program is ended, its pane
is removed, and `DeadlineExceeded` or `RequestCancelled` is raised. The program
gets `SIGTERM`, and `SIGKILL` when it still runs two seconds later; its
descendants get only the hangup of the terminal. This cleanup has its own
budget, so it still runs after the deadline, and a failure of it joins the first
one in a `CompositeException`. When the program has ended and only the removal
of its pane fails, [`ProgramCleanupError`](@ref) holds the result.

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
