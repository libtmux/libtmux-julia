isdefined(@__MODULE__, :AttachedClient) ||
    include(joinpath(@__DIR__, "support", "attached_client.jl"))
using .AttachedClient

isdefined(Main, :OwnedTmux) || include("support/owned_tmux.jl")

using Test, LibTmux

# An owned program is read from a pane that tmux retains. The cases run from the
# release the capability registry states for it; an older daemon is asked for a
# program through every entry point and must refuse without creating anything.
# A program is a system tool called directly, or a Julia stand-in where no tool
# has the behaviour.
program_supported = LibTmux._version_at_least(
    last(split(readchomp(`$(get(ENV, "LIBTMUX_TEST_TMUX", "tmux")) -V`))),
    LibTmux.PROGRAM_MINIMUM_TMUX,
)
program_supported ||
    @warn "owned-program tests skipped: the test tmux is below $(LibTmux.PROGRAM_MINIMUM_TMUX)"

# A server with one session of the caller's own, which no program call may
# remove, and tmux's own view of the server to check against.
function program_server(f)
    OwnedTmux.with_tmux() do fixture
        server = Server(socket_path=fixture.socket, tmux=fixture.tmux)
        keep = new_session(server; name="keep", command=["/bin/cat"], timeout=60)
        native(args...) = readlines(ignorestatus(OwnedTmux.tmuxcmd(fixture, args...)))
        f(server, keep, native)
    end
end

function program_failure(f)
    try
        f()
    catch error
        error
    end
end

# Call `f` with a server whose client runs the shell code `before` ahead of tmux,
# and with the path of that client, which the code knows as `$0`.
function scripted_program(f, server, before)
    mktempdir(; prefix="ltj-program-") do directory
        script = joinpath(directory, "tmux")
        text = "#!/bin/sh\nreal=$(repr(server.tmux))\n$before\nexec \"\$real\" \"\$@\"\n"
        write(script, text)
        chmod(script, 0o700)
        f(Server(socket_path=server.socket_path, tmux=script), script)
    end
end

# A program that ignores `signals`, writes its process ID to `file` and closes
# its terminal. It ends by itself once the directory of `file` is gone.
function detached_argv(file, signals)
    script =
        "trap '' $signals; echo \$\$ > \"\$1.new\"; exec <&- >&- 2>&-; " *
        "mv \"\$1.new\" \"\$1\"; while [ -d \"\$2\" ]; do sleep 0.1; done"
    ["sh", "-c", script, "sh", file, dirname(file)]
end
function still_runs(file)
    pid = parse(Int, readchomp(file))
    ccall(:uv_kill, Cint, (Cint, Cint), pid, 0) == 0
end

@testset "tmux's pane status is read on every platform" begin
    status = LibTmux._program_status
    @test status("0", "", "") === nothing
    @test status("1", "7", "") == (7, nothing)
    @test status("1", "0", "") == (0, nothing)
    @test status("1", "", "15") == (nothing, 15)
    # tmux has the status before it has closed the terminal.
    @test status("0", "7", "") == (7, nothing)
    @test status("0", "", "15") == (nothing, 15)
    # macOS and the BSDs report the signal by name.
    @test status("1", "", "TERM") == (nothing, 15)
    @test status("1", "", "kill") == (nothing, 9)
    @test status("1", "", "SIGUSR1") == (nothing, 30)
    # A dead pane holds a status or a signal.
    @test_throws ArgumentError status("1", "", "")
    @test_throws ArgumentError status("1", "", "NOSUCH")
    @test_throws ArgumentError status("1", "seven", "")
    @test_throws ArgumentError status("2", "", "")

    pane = PaneRef(ServerIdentity(socket_path="/s", generation="10:20"), "%1")
    answer(line) = CommandResult(
        UInt8[],
        Vector{UInt8}("unknown command: other|\nunknown command: " * line * "\n"),
        1,
        0,
    )
    function parse_answer(line)
        result = answer(line)
        fields = LibTmux._program_fields(result, "M")
        LibTmux._program_parse(result, fields, pane, 41)
    end
    # tmux 3.8 reports no process for a dead pane; earlier releases keep it.
    @test parse_answer("M%1/1/7///1/10/20/0/0/41/1|").status == (7, nothing)
    @test parse_answer("M%1/1//TERM/41/1/10/20/0/0/41/1|").status == (nothing, 15)
    running = parse_answer("M%1/0///41/1/10/20/0/0/41/1|")
    @test running.status === nothing && running.named && !running.closed
    @test !running.piped && parse_answer("M%1/0///41/1/10/20/0/1/41/1|").piped
    # tmux 3.8 names no process once the terminal is closed, and the program
    # can still run.
    unnamed = parse_answer("M%1/0////1/10/20/0/0/41/1|")
    @test unnamed.status === nothing && !unnamed.named && !unnamed.closed
    # The status is collected and the terminal is still open.
    collected = parse_answer("M%1/0/7//41/1/10/20/0/0/41/1|")
    @test collected.status == (7, nothing) && !collected.closed
    # Another process in the pane, running or exited, is not the program.
    # Without a named process the command still tells it apart, and a respawn
    # that failed has the process ID -1 on tmux 3.7. From 3.8a an emptied pane
    # has no terminal name.
    for line in (
        "M%1/0///42/1/10/20/0/0/41/1|",
        "M%1/1/7//42/1/10/20/0/0/41/1|",
        "M%1/1/7///1/10/20/0/0/41/0|",
        "M%1/1/7///1/10/20/0/0/42/1|",
        "M%1/0///-1/1/10/20/0/0/41/1|",
        "M%1/0////0/10/20/0/0/41/1|",
    )
        failure = program_failure(() -> parse_answer(line))
        @test failure isa ProgramLost && failure.reason === :replaced
    end
    @test_throws StaleReference parse_answer("M%1/1/7///1/10/21/0/0/41/1|")
    # The pane is gone: tmux answers with empty fields, or for another pane
    # when a client is attached.
    for line in ("M/////0/10/20////0|", "M%2/1/7///1/10/20/0/0/41/1|")
        failure = program_failure(() -> parse_answer(line))
        @test failure isa ProgramLost && failure.reason === :pane_gone
        failure isa ProgramLost && @test failure.pane == "%1"
    end
    # tmux stopped writing the line: no answer, wherever it stopped.
    whole = "M%1/1/7///1/10/20/0/0/41/1|"
    for length = 1:(ncodeunits(whole)-1)
        @test parse_answer(whole[1:length]) === nothing
    end
    @test parse_answer("M%1/1/7///1/10/20/0/0/41/0") === nothing
    # A field is unreadable, or the answer is another command's.
    @test_throws CommandError parse_answer("M%1/1//NOSUCH//1/10/20/0/0/41/1|")
    @test_throws CommandError parse_answer("M%1/1/7///1/10/20//0/41/1|")
    @test_throws CommandError parse_answer("M%1/1///41/1/10/20/0/0/41/1|")
    @test_throws CommandError parse_answer("N%1/1/7///1/10/20/0/0/41/1|")
end

if !program_supported
    @testset "an older tmux refuses owned programs" begin
        program_server() do server, keep, native
            # tmux's own view of the server: a refused call leaves it as it was.
            function listing()
                sessions = native("list-sessions", "-F", "#{session_id} #{session_name}")
                windows = native("list-windows", "-a", "-F", "#{window_id}")
                panes = native("list-panes", "-a", "-F", "#{pane_id} #{pane_dead}")
                (; sessions, windows, panes)
            end
            before = listing()
            @test before.sessions == [string(keep.id) * " keep"]
            @test length(before.windows) == 1 && endswith(only(before.panes), " 0")
            attempts = (
                () -> start_program(server, ["true"]),
                () -> start_program(server, ["true"]; session=keep),
                () -> run_program(server, ["true"]),
                () -> with_program(_ -> error("started"), server, ["true"]),
            )
            for attempt in attempts
                failure = program_failure(attempt)
                @test failure isa UnsupportedCapability &&
                      failure.operation === :start_program
                failure isa UnsupportedCapability &&
                    @test occursin(LibTmux.PROGRAM_MINIMUM_TMUX, failure.detail)
                @test listing() == before
            end
        end
    end
end

@testset "owned programs" begin
    program_server() do server, keep, native
        # Below the registry's release the testset above asserts the refusal.
        program_supported || return nothing
        panes_now() = native("list-panes", "-a", "-F", "#{pane_id}")
        sessions_now() = native("list-sessions", "-F", "#{session_name}")
        windows_kept() = native("list-windows", "-t", string(keep.id), "-F", "#{window_id}")
        entry = panes_now()
        release = last(split(readchomp(`$(server.tmux) -V`)))

        # What tmux answers to the check it makes before it sends a signal.
        function signals_reach(program)
            pane, pid = getfield(program, :_pane), getfield(program, :_pid)
            check = LibTmux._program_held(pane, pid; running=true)
            answer = "display-message -p held"
            native("if-shell", "-F", "-t", string(pane.id), check, answer) == ["held"]
        end

        # tmux can drop the end of the output of a program that exits right
        # after writing. A program whose output is asserted here stays until
        # `marker` is on its screen and exits when a key arrives.
        function shown(command, marker)
            with_program(server, command) do program
                wait_for_text(server, program.pane, marker; baseline=true, timeout=60)
                send_keys(server, program.pane, "Enter")
                fetch(program; timeout=60)
            end
        end

        @testset "an exit status and the output are reported" begin
            # The status of a program that exits at once is exact everywhere.
            child = Main.StandIns.julia_argv("println(\"ready\"); exit(7)")
            result = run_program(server, child; timeout=60)
            @test result.exitcode == 7 && result.termsignal === nothing
            @test result.dropped_bytes == 0
            staying = Main.StandIns.julia_argv("println(\"ready\"); readline(); exit(7)")
            result = shown(staying, "ready")
            @test result.exitcode == 7 && result.termsignal === nothing
            @test result.output == "ready\n" && result.dropped_bytes == 0
        end

        @testset "a signal that ends the program is reported" begin
            with_program(server, ["sleep", "300"]) do program
                @test program.pane isa PaneRef && program.server === server
                @test isopen(program)
                @test kill(program) === nothing
                result = fetch(program; timeout=30)
                @test result.termsignal == Base.SIGTERM && result.exitcode === nothing
                # A program that has exited is left alone.
                @test kill(program) === nothing
            end
            with_program(server, ["sleep", "300"]) do program
                kill(program, Base.SIGKILL)
                @test fetch(program; timeout=30).termsignal == Base.SIGKILL
                @test_throws ArgumentError kill(program, 0)
            end
        end

        @testset "a program that closes its terminal is still observed" begin
            mktempdir(; prefix="ltj-program-") do directory
                closed, leave = joinpath(directory, "closed"), joinpath(directory, "leave")
                # tmux hangs the program up when it closes the terminal.
                script =
                    "trap '' HUP; exec </dev/null >/dev/null 2>&1; : > \"\$1\"; " *
                    "while [ ! -e \"\$2\" ]; do sleep 0.1; done; exit 5"
                with_program(server, ["sh", "-c", script, "sh", closed, leave]) do program
                    id = string(program.pane.id)
                    fields = "#{pane_dead} #{pane_pid}"
                    holds() = only(native("display-message", "-p", "-t", id, fields))
                    @test timedwait(() -> ispath(closed), 30) === :ok
                    if LibTmux._version_at_least(release, "3.8")
                        # tmux 3.8 names no process now.
                        @test timedwait(() -> holds() == "0 ", 30) === :ok
                    else
                        @test startswith(holds(), "0 ") && holds() != "0 "
                    end
                    waited = program_failure(() -> wait(program; timeout=1))
                    @test waited isa DeadlineExceeded
                    touch(leave)
                    @test fetch(program; timeout=30).exitcode == 5
                end
            end
        end

        @testset "a program that closes its terminal can be ended" begin
            mktempdir(; prefix="ltj-program-") do directory
                detached(name, signals) = detached_argv(joinpath(directory, name), signals)
                alive(name) = still_runs(joinpath(directory, name))
                with_program(server, detached("killed", "HUP")) do program
                    file = joinpath(directory, "killed")
                    @test timedwait(() -> ispath(file), 30) === :ok
                    id = string(program.pane.id)
                    named = LibTmux._version_at_least(release, "3.8") ? "0 0" : "0 1"
                    fields = "#{pane_dead} #{?pane_pid,1,0}"
                    holds() = only(native("display-message", "-p", "-t", id, fields))
                    @test timedwait(() -> holds() == named, 30) === :ok
                    @test alive("killed") && signals_reach(program)
                    @test kill(program) === nothing
                    @test fetch(program; timeout=30).termsignal == Base.SIGTERM
                    # Once collected, the process ID is not signalled again.
                    @test !alive("killed") && !signals_reach(program)
                    @test kill(program) === nothing
                end
                # The caller of these has no handle to end them with.
                failure = program_failure() do
                    run_program(server, detached("timeout", "HUP"); timeout=8)
                end
                @test failure isa DeadlineExceeded
                @test ispath(joinpath(directory, "timeout")) && !alive("timeout")
                @test panes_now() == entry && sessions_now() == ["keep"]
                # This one ignores the first signal as well.
                token = CancellationToken()
                run = @async program_failure() do
                    stubborn = detached("cancelled", "HUP TERM")
                    run_program(server, stubborn; timeout=60, cancel=token)
                end
                file = joinpath(directory, "cancelled")
                @test timedwait(() -> ispath(file), 30) === :ok
                cancel!(token)
                @test fetch(run) isa RequestCancelled && !alive("cancelled")
                @test panes_now() == entry && sessions_now() == ["keep"]
            end
        end

        @testset "a start that is given up ends the program it started" begin
            # The hook holds up the start once the program has been recorded.
            # The program closes its terminal, so that on tmux 3.8 the record is
            # all that still names it.
            mktempdir(; prefix="ltj-program-") do directory
                gate = joinpath(directory, "gate")
                touch(gate)
                hold = "run-shell 'while [ -e $gate ]; do sleep 0.1; done'"
                hook = "if-shell -F '#{@libtmux-program}' \"$hold\""
                native("set-hook", "-g", "after-set-option", hook)
                for (name, start) in (("start", start_program), ("run", run_program)),
                    (place, session) in (("own", nothing), ("caller", keep))

                    file = joinpath(directory, name * "-" * place)
                    token = CancellationToken()
                    call = @async program_failure() do
                        argv = detached_argv(file, "HUP")
                        start(server, argv; session, timeout=60, cancel=token)
                    end
                    @test timedwait(() -> ispath(file), 30) === :ok
                    cancel!(token)
                    @test fetch(call) isa RequestCancelled && !still_runs(file)
                    @test panes_now() == entry && sessions_now() == ["keep"]
                end
                # The same for a deadline, and for a program that ignores the
                # first signal too.
                file = joinpath(directory, "deadline")
                failure = program_failure() do
                    run_program(server, detached_argv(file, "HUP TERM"); timeout=8)
                end
                @test failure isa DeadlineExceeded && failure.sent
                @test ispath(file) && !still_runs(file)
                @test panes_now() == entry && sessions_now() == ["keep"]
                native("set-hook", "-gu", "after-set-option")
                rm(gate)
            end
        end

        @testset "a signal is sent or named as not sent" begin
            # The client gives tmux a check that is empty, which is what tmux
            # makes of one it cuts off, the same for the job that sends, or a job
            # whose signal is refused.
            edit = raw"""
                for switch in check job refusal; do
                    [ -e "$0.$switch" ] || continue
                    case "$*" in *'#{==:#{pane_id}'*) ;; *) continue ;; esac
                    [ "$switch" = refusal ] || rm "$0.$switch"
                    for argument; do
                        shift
                        case "$switch $argument" in
                        'check #{==:#{pane_id}'*) argument= ;;
                        "job if-shell 's="*)
                            argument="if-shell ''${argument#*&& s=??}" ;;
                        "refusal if-shell 's="*)
                            argument="${argument%%kill -*}false -${argument#*kill -}" ;;
                        esac
                        set -- "$@" "$argument"
                    done
                done
                """
            scripted_program(server, edit) do scripted, script
                # It counts the signals that arrive.
                counted = "n=0; trap 'n=\$((n+1)); echo got \$n' INT; echo ready; "
                counted *= "while :; do sleep 0.1; done"
                program = start_program(scripted, ["sh", "-c", counted]; timeout=30)
                wait_for_text(server, program.pane, "ready"; baseline=true, timeout=30)
                touch(script * ".refusal")
                interrupt() = kill(program, Base.SIGINT; timeout=30)
                failure = program_failure(interrupt)
                rm(script * ".refusal")
                @test failure isa CommandError && failure.command == "kill"
                # A job that was cut off sends nothing, and is asked for again.
                touch(script * ".job")
                @test interrupt() === nothing && !ispath(script * ".job")
                wait_for_text(server, program.pane, "got 1"; baseline=true, timeout=30)
                @test_throws DeadlineExceeded wait(program; timeout=0.5)
                shown_rows = native("capture-pane", "-p", "-t", string(program.pane.id))
                @test count(startswith("got"), shown_rows) == 1
                # A check that was cut off sends nothing, and is made again.
                touch(script * ".check")
                @test kill(program) === nothing && !ispath(script * ".check")
                @test fetch(program; timeout=30).termsignal == Base.SIGTERM
                # The same for the check in front of the removal.
                touch(script * ".check")
                @test close(program) === nothing && !ispath(script * ".check")
                @test panes_now() == entry && sessions_now() == ["keep"]
            end
        end

        @testset "a start whose report is cut off does not start twice" begin
            cut = raw"""
                case "$*" in *respawn-pane*)
                    "$real" "$@" 2> "$0.stderr"
                    code=$?
                    sed 's/|$//' "$0.stderr" >&2
                    exit "$code" ;;
                esac
                """
            scripted_program(server, cut) do scripted, script
                file = script * ".starts"
                argv = ["sh", "-c", "echo start >> \"\$1\"; exit 7", "sh", file]
                @test run_program(scripted, argv; timeout=30).exitcode == 7
                @test readlines(file) == ["start"]
            end
            # tmux can cut off what it records on the pane as well. The start
            # completes it, and so does the cleanup of a start that is cancelled
            # before, also when the checks for that are cut off at first.
            cut = raw"""
                case "$*" in *respawn-pane*)
                    for argument; do
                        shift
                        case "$argument" in
                        '#{pane_pid} #{'*) argument='#{pane_pid} ' ;;
                        esac
                        set -- "$@" "$argument"
                    done
                    "$real" "$@"
                    code=$?
                    until [ -e "$0.pid" ]; do sleep 0.1; done
                    for i in $(seq 300); do [ -e "$0.hold" ] && sleep 0.1; done
                    exit "$code" ;;
                *'#{m/r:'*)
                    if [ ! -e "$0.cleanup" ]; then
                        touch "$0.cleanup"
                        for argument; do
                            shift
                            case "$argument" in '#{&&:'*) argument= ;; esac
                            set -- "$@" "$argument"
                        done
                    fi ;;
                esac
                """
            scripted_program(server, cut) do scripted, script
                file, hold, checked = script .* (".pid", ".hold", ".cleanup")
                # tmux must still name the process, so this one keeps its terminal.
                stays = ["sh", "-c", "echo \$\$ > \"\$1\"; exec sleep 300", "sh", file]
                program = start_program(scripted, stays; timeout=30)
                @test ispath(checked) && still_runs(file)
                @test_throws DeadlineExceeded wait(program; timeout=0.5)
                kill(program, Base.SIGKILL)
                @test fetch(program; timeout=30).termsignal == Base.SIGKILL
                close(program)
                foreach(rm, (file, checked))
                argv = detached_argv(file, "HUP")
                touch(hold)
                token = CancellationToken()
                start = @async program_failure() do
                    start_program(scripted, argv; timeout=60, cancel=token)
                end
                @test timedwait(() -> ispath(file), 30) === :ok
                cancel!(token)
                @test fetch(start) isa RequestCancelled
                rm(hold)
                @test ispath(checked) && !still_runs(file)
                @test panes_now() == entry && sessions_now() == ["keep"]
                # A start completes the record of its own process only.
                id, option = only(entry), LibTmux._PROGRAM_OPTION
                pid = only(native("display-message", "-p", "-t", id, "#{pane_pid}"))
                answers = map(("$pid ", pid, "1$pid ", "$pid sleep 1")) do record
                    native("set-option", "-p", "-t", id, option, record)
                    native("display-message", "-p", "-t", id, LibTmux._PROGRAM_UNFINISHED)
                end
                native("set-option", "-p", "-u", "-t", id, option)
                @test only.(answers) == ("1", "1", "0", "0")
            end
        end

        @testset "a pane whose ID was never learned is found again" begin
            # The first listing is cut off in each of its rows.
            cut = raw"""
                case "$*" in *list-panes*)
                    if [ ! -e "$0.listed" ]; then
                        touch "$0.listed"
                        "$real" "$@" | sed 's/|$//'
                        exit 0
                    fi ;;
                esac
                """
            scripted_program(server, cut) do scripted, script
                lost = LibTmux._program_placeholder("libtmux-program-cut")
                native("new-window", "-d", "-t", "keep:", lost...)
                @test length(panes_now()) == 2
                LibTmux._program_abandon(scripted, "libtmux-program-cut")
                @test ispath(script * ".listed") && panes_now() == entry
            end
        end

        @testset "the signal does not need ps" begin
            # The process status file is the fallback, where there is one.
            if ispath("/proc/self/status")
                mktempdir(; prefix="ltj-program-") do directory
                    symlink(Sys.which("sed"), joinpath(directory, "sed"))
                    path = only(native("show-environment", "-g", "PATH"))
                    with_program(server, ["sleep", "300"]) do program
                        native("set-environment", "-g", "PATH", directory)
                        sent = program_failure(() -> kill(program))
                        native("set-environment", "-g", split(path, '='; limit=2)...)
                        @test sent === nothing
                        @test fetch(program; timeout=30).termsignal == Base.SIGTERM
                    end
                end
            end
        end

        @testset "a signal that is given up leaves the server alone" begin
            # Through tmux 3.7c the server ends when a job of `run-shell` prints
            # or fails after its client has gone. This `ps` holds the job until
            # the caller has given up, and can hide the process from it.
            mktempdir(; prefix="ltj-program-") do directory
                gate, asked, hidden = joinpath.(directory, ("gate", "asked", "hidden"))
                ps = joinpath(directory, "ps")
                write(
                    ps,
                    """#!/bin/sh
echo >> $asked
for i in \$(seq 300); do [ -e $gate ] && sleep 0.1; done
[ -e $hidden ] && echo 1 || exec $(Sys.which("ps")) "\$@"
echo >> $asked.done
""",
                )
                chmod(ps, 0o700)
                path = only(native("show-environment", "-g", "PATH"))
                name, value = split(path, '='; limit=2)
                native("set-environment", "-g", name, "$directory:$value")
                for late in (false, true), hides in (false, true)
                    program = start_program(server, ["sleep", "300"]; timeout=30)
                    foreach(file -> rm(file; force=true), (asked, hidden))
                    touch(gate)
                    hides && touch(hidden)
                    token = CancellationToken()
                    given_up = @async program_failure() do
                        kill(program; timeout=late ? 5 : 60, cancel=token)
                    end
                    @test timedwait(() -> ispath(asked), 30) === :ok
                    late || cancel!(token)
                    @test fetch(given_up) isa (late ? DeadlineExceeded : RequestCancelled)
                    rm(gate)
                    # The job ends now, and the server with both sessions stays.
                    sleep(1)
                    @test length(sessions_now()) == 2 && "keep" in sessions_now()
                    @test close(program) === nothing
                end
                native("set-environment", "-g", name, value)
            end
            @test panes_now() == entry && sessions_now() == ["keep"]
        end

        @testset "a descendant that holds the terminal does not delay the exit" begin
            mktempdir(; prefix="ltj-program-") do directory
                hold, ended = joinpath(directory, "hold"), joinpath(directory, "ended")
                touch(hold)
                # The rows before the exit can still be unread at the exit.
                script =
                    "trap '' HUP; seq 1 5000; " *
                    "(while [ -e \"\$1\" ]; do sleep 0.1; done; " *
                    ": > \"\$2\") & exit 3"
                command = ["sh", "-c", script, "sh", hold, ended]
                result = run_program(server, command; timeout=30)
                @test result.exitcode == 3 && !ispath(ended)
                rm(hold)
                @test timedwait(() -> ispath(ended), 30) === :ok
            end
            # tmux closes the terminal once nothing is left to read, which a
            # descendant that writes without a pause prevents. This one ends
            # after eight seconds, and the exit is known long before.
            flood = "(yes noise & sleep 8; kill -KILL \$!) & sleep 0.3; exit 3"
            with_program(server, ["sh", "-c", "trap '' HUP; $flood"]) do program
                @test wait(program; timeout=5) === nothing
                result = fetch(program; timeout=5)
                @test result.exitcode == 3 && occursin("noise", result.output)
                # The process has been collected, so there is nothing to signal.
                @test kill(program) === nothing
            end
        end

        @testset "the log of a user's pipe is complete" begin
            mktempdir(; prefix="ltj-program-") do directory
                log, gate = joinpath(directory, "log"), joinpath(directory, "gate")
                piped(reader, arguments; timeout) =
                    with_program(server, ["sh", "-c", arguments, "sh", gate]) do program
                        native("pipe-pane", "-t", string(program.pane.id), reader)
                        touch(gate)
                        @elapsed(result = fetch(program; timeout)), result
                    end
                rows = "until [ -e \"\$1\" ]; do sleep 0.1; done; seq 1 200000; exit 7"
                # This command starts to read long after the program has exited.
                _, result = piped("sleep 6; cat > $log", rows; timeout=90)
                @test result.exitcode == 7
                whole() = isfile(log) && endswith(read(log, String), "\n200000\r\n")
                @test timedwait(whole, 30) === :ok && countlines(log) == 200000
                # One that reads nothing does not turn the exit into a timeout.
                rm(gate)
                elapsed, result = piped("sleep 30", rows; timeout=12)
                @test result.exitcode == 7 && elapsed > 4
            end
            @test panes_now() == entry && sessions_now() == ["keep"]
        end

        @testset "a program that exits at once is still observed" begin
            for _ = 1:5
                @test run_program(server, ["true"]; timeout=30).exitcode == 0
                @test run_program(server, ["false"]; timeout=30).exitcode == 1
            end
            # A program that tmux cannot execute has exited at once too.
            absent = ["/nonexistent/libtmux-program", "argument"]
            @test run_program(server, absent; timeout=30).exitcode == 1
        end

        @testset "a hook that prints or fails changes no result" begin
            hooks = ("after-set-option", "after-capture-pane", "after-kill-pane")
            for hook in hooks, action in ("run-shell 'exit 1'", "display-message -p noise")
                # What a hook on the capture prints is part of the capture.
                max_bytes = hook == "after-capture-pane" ? 0 : 65536
                native("set-hook", "-g", hook, action)
                result = program_failure() do
                    run_program(server, ["sh", "-c", "exit 7"]; max_bytes, timeout=30)
                end
                native("set-hook", "-gu", hook)
                @test result isa ProgramResult && result.exitcode == 7
                @test panes_now() == entry && sessions_now() == ["keep"]
            end
        end

        @testset "a removal that fails keeps the result" begin
            refuse = raw"""case "$*" in *kill-pane*) echo refused >&2; exit 1 ;; esac"""
            scripted_program(server, refuse) do scripted, script
                failure = program_failure() do
                    run_program(scripted, ["sh", "-c", "exit 7"]; timeout=30)
                end
                @test failure isa ProgramCleanupError
                @test failure.value isa ProgramResult && failure.value.exitcode == 7
                @test failure.cause isa CommandError && failure.cause.command == "close"
                @test occursin("tmux close failed", sprint(showerror, failure))
                native("kill-pane", "-t", only(setdiff(panes_now(), entry)))
                @test panes_now() == entry && sessions_now() == ["keep"]
            end
        end

        @testset "each argument reaches the program unchanged" begin
            arguments = ["a b", "\$HOME", "", "x;", "#{pane_id}", "'q' \"d\" \\;"]
            echo = Main.StandIns.julia_argv(
                "foreach(a -> println('[', a, ']'), ARGS); println(\"shown\"); readline()",
                arguments...,
            )
            result = shown(echo, "shown")
            @test result.exitcode == 0
            @test result.output ==
                  join("[" * argument * "]\n" for argument in arguments) * "shown\n"

            # One element names the executable alone. tmux hands one argument
            # to a shell as a command line, which would split this path. The
            # status carries the answer, because these programs exit at once.
            mktempdir(; prefix="ltj-program-") do directory
                lone = Main.StandIns.install(
                    joinpath(directory, "one \$HOME;"),
                    "exit(40 + length(ARGS))",
                )
                @test run_program(server, [lone]; timeout=60).exitcode == 40

                value = "a b; \$HOME"
                inspect = Main.StandIns.julia_argv(
                    "exit(get(ENV, \"LIBTMUX_PROGRAM\", \"\") == ARGS[1] && " *
                    "realpath(pwd()) == ARGS[2] ? 41 : 42)",
                    value,
                    realpath(directory),
                )
                result = run_program(
                    server,
                    inspect;
                    environment=["LIBTMUX_PROGRAM" => value],
                    start_directory=directory,
                    timeout=60,
                )
                @test result.exitcode == 41
            end
        end

        # The program stays after its output so that tmux has read all of it:
        # tmux can drop what the terminal still holds at the exit.
        @testset "the output is a bounded tail" begin
            mktempdir(; prefix="ltj-program-") do directory
                file = joinpath(directory, "lines")
                write(file, join(1:5000, "\n") * "\n")
                follow = ["tail", "-n", "+1", "-f", file]
                with_program(server, follow) do program
                    wait_for_text(server, program.pane, "5000"; baseline=true, timeout=30)
                    kill(program)
                    whole = fetch(program; timeout=30)
                    @test whole.termsignal == Base.SIGTERM && whole.dropped_bytes == 0
                    @test endswith(whole.output, "4999\n5000\n")
                    result = fetch(program; max_bytes=64, timeout=30)
                    @test result.termsignal == Base.SIGTERM
                    @test ncodeunits(result.output) == 64
                    @test endswith(whole.output, result.output)
                    # The read took the rows a tail of 64 bytes needs, not
                    # the history above them.
                    @test 0 < result.dropped_bytes < ncodeunits(whole.output) - 64
                    status = fetch(program; max_bytes=0, timeout=30)
                    @test status.termsignal == Base.SIGTERM
                    @test status.output == "" && status.dropped_bytes == 0
                end
            end
        end

        @testset "a pane that holds more than one read returns is still read" begin
            native("set-option", "-g", "history-limit", "200000")
            line = "x"^79
            flood = ["sh", "-c", "yes " * line * " | head -n 130000; exit 3"]
            with_program(server, flood) do program
                @test wait(program; timeout=120) === nothing
                id = string(program.pane.id)
                held = only(native("display-message", "-p", "-t", id, "#{history_size}"))
                # More than the eight mebibytes one tmux command returns by default.
                @test parse(Int, held) * 80 > 8 * 1024^2
                result = fetch(program; max_bytes=160, timeout=60)
                @test result.exitcode == 3 && result.dropped_bytes > 0
                @test ncodeunits(result.output) == 160
                @test all(in(('x', '\n')), result.output)
                status = fetch(program; max_bytes=0, timeout=60)
                @test status.exitcode == 3 && status.output == ""
            end
            # Short rows: the first read holds less than the tail, and later
            # ones go up until they hold it, or the whole pane.
            count = ["sh", "-c", "seq 1 5000; sleep 1; exit 4"]
            with_program(server, count) do program
                whole = join(1:5000, "\n") * "\n"
                tail = fetch(program; max_bytes=20000, timeout=60)
                @test tail.output == last(whole, 20000) && tail.dropped_bytes > 0
                all_of_it = fetch(program; timeout=60)
                @test all_of_it.output == whole && all_of_it.dropped_bytes == 0
                exact = fetch(program; max_bytes=ncodeunits(whole), timeout=60)
                @test exact.output == whole && exact.dropped_bytes == 0
                largest = fetch(program; max_bytes=67108864, timeout=60)
                @test largest.output == whole && largest.exitcode == 4
            end
            native("set-option", "-gu", "history-limit")
        end

        @testset "blank rows at the end do not hide the tail" begin
            script = "printf 'needle\\n'; yes '' | head -n 200; sleep 1; exit 4"
            blanks = ["sh", "-c", script]
            with_program(server, blanks) do program
                result = fetch(program; max_bytes=6, timeout=60)
                @test result.exitcode == 4
                @test result.output == "eedle\n" && result.dropped_bytes == 1
            end
            @test run_program(server, blanks; max_bytes=0, timeout=60).output == ""
        end

        @testset "the tail starts at a whole character" begin
            accents = ["sh", "-c", "printf '\\303\\251\\303\\251\\303\\251\\n'; sleep 1"]
            with_program(server, accents) do program
                @test fetch(program; timeout=60).output == "ééé\n"
                result = fetch(program; max_bytes=4, timeout=60)
                @test result.output == "é\n" && result.dropped_bytes == 4
            end
        end

        @testset "a wait that times out leaves the program running" begin
            with_program(server, ["sleep", "300"]) do program
                failure = program_failure(() -> wait(program; timeout=0.3))
                @test failure isa DeadlineExceeded && failure.timeout == 0.3
                id = string(program.pane.id)
                @test native("display-message", "-p", "-t", id, "#{pane_dead}") == ["0"]
                kill(program)
                @test wait(program; timeout=30) === nothing
            end
        end

        @testset "cleanup removes the pane and nothing else" begin
            @test panes_now() == entry && sessions_now() == ["keep"]
            program = start_program(server, ["sleep", "300"])
            @test string(program.pane.id) in panes_now()
            @test length(sessions_now()) == 2
            @test close(program) === nothing
            @test panes_now() == entry && sessions_now() == ["keep"]
            @test !isopen(program) && close(program) === nothing
            @test_throws ArgumentError fetch(program)
            @test_throws ArgumentError wait(program)
            @test_throws ArgumentError kill(program)

            # In a session of the caller's, only the program's window goes.
            before = windows_kept()
            with_program(server, ["sleep", "300"]; session=keep) do program
                @test sessions_now() == ["keep"]
                @test length(windows_kept()) == length(before) + 1
            end
            @test windows_kept() == before && panes_now() == entry

            # A deadline that passes still removes the pane. The error of a
            # start that ran out of time holds what was left of the deadline.
            failure =
                program_failure(() -> run_program(server, ["sleep", "300"]; timeout=0.5))
            @test failure isa DeadlineExceeded && 0 < failure.timeout <= 0.5
            @test panes_now() == entry && sessions_now() == ["keep"]

            # A failure in the block is the caller's, and the pane still goes.
            failure = program_failure() do
                with_program(_ -> error("block failed"), server, ["sleep", "300"])
            end
            @test failure isa ErrorException && failure.msg == "block failed"
            @test panes_now() == entry && sessions_now() == ["keep"]
        end

        @testset "invalid arguments create no pane" begin
            @test_throws ArgumentError start_program(server, String[])
            @test_throws ArgumentError start_program(server, "true")
            @test_throws ArgumentError start_program(server, ["-true", "x"])
            @test_throws ArgumentError start_program(
                server,
                ["true"];
                environment=["bad name" => "x"],
            )
            @test_throws ArgumentError run_program(server, ["true"]; max_bytes=-1)
            @test_throws ArgumentError run_program(server, ["true"]; max_bytes=67108865)
            @test_throws ArgumentError run_program(server, ["true"]; max_bytes=true)
            @test_throws ArgumentError run_program(server, ["true"]; interval=0)
            @test panes_now() == entry && sessions_now() == ["keep"]
        end

        @testset "a command that is too long is refused before any pane" begin
            scripted_program(server, "touch \"\$0.calls\"") do scripted, script
                for length in (14 * 1024, 14 * 1024 - 300)
                    argv = ["sleep", "x"^length]
                    @test_throws ArgumentError start_program(scripted, argv)
                end
                @test !ispath(script * ".calls")
            end
        end

        @testset "a target session does not extend the deadline" begin
            # The first command takes half of the deadline, and the creation does
            # not return. The error holds what was left for the command it ended.
            slow = raw"""
                [ -e "$0.first" ] || { touch "$0.first"; sleep 2; }
                case "$*" in *new-window*) exec sleep 60 ;; esac
                """
            scripted_program(server, slow) do scripted, script
                failure = program_failure() do
                    start_program(scripted, ["sleep", "300"]; session=keep, timeout=4)
                end
                @test failure isa DeadlineExceeded && failure.timeout <= 2
                @test panes_now() == entry
            end
        end

        @testset "an older daemon that takes the socket is refused" begin
            # The release is read for the call, and again when the creation does
            # not find the daemon it expects. The client answers that second read
            # as a daemon below the release would.
            older = raw"""
                case "$*" in *'run-shell -C libtmux-version-'*)
                    if [ -e "$0.read" ] && [ ! -e "$0.older" ]; then
                        touch "$0.older"
                        for marker; do :; done
                        printf 'unknown command: %s3.6b\n' "${marker%\#\{version\}}" >&2
                        exit 1
                    fi
                    touch "$0.read" ;;
                esac
                """
            scripted_program(server, older) do scripted, script
                LibTmux._remember_release!(scripted, "9.9")
                failure = program_failure(() -> start_program(scripted, ["true"]))
                @test ispath(script * ".older")
                @test failure isa UnsupportedCapability
                @test panes_now() == entry && sessions_now() == ["keep"]
            end
        end

        @testset "a start that fails leaves no pane behind" begin
            panes_left() = panes_now() == entry && sessions_now() == ["keep"]
            mktempdir(; prefix="ltj-program-") do directory
                # A client that forwards to tmux, except that one that creates
                # a pane does not return, and one that respawns one is refused.
                script = joinpath(directory, "tmux")
                write(
                    script,
                    """#!/bin/sh
case "\$*" in
*new-session* | *new-window*)
    $(repr(server.tmux)) "\$@"
    code=\$?
    [ -e "\$0.stall" ] && exec sleep 60
    exit "\$code"
    ;;
*respawn-pane*)
    echo refused >&2
    exit 1
    ;;
*kill-pane*)
    [ -e "\$0.keep" ] && exit 1
    ;;
esac
exec $(repr(server.tmux)) "\$@"
""",
                )
                chmod(script, 0o700)
                scripted = Server(socket_path=server.socket_path, tmux=script)
                for session in (nothing, keep)
                    # The creation reply cannot be read, or tmux made the pane
                    # and reports the failure of a hook.
                    hook = session === nothing ? "after-new-session" : "after-new-window"
                    for (action, expected) in (
                        "display-message -p noise" => CreationResponseError,
                        "kill-pane -t %9999" => CommandError,
                        "run-shell 'exit 1'" => CommandError,
                    )
                        native("set-hook", "-g", hook, action)
                        failure = program_failure() do
                            start_program(server, ["true"]; session)
                        end
                        native("set-hook", "-gu", hook)
                        @test failure isa expected
                        # The message names the hook that failed.
                        reason = "'exit 1' returned 1"
                        occursin("exit 1", action) &&
                            @test occursin(reason, sprint(showerror, failure))
                        @test panes_left()
                    end

                    # tmux refuses the program after the pane exists.
                    failure = program_failure() do
                        start_program(scripted, ["true"]; session)
                    end
                    @test failure isa CommandError && failure.command == "start_program"
                    @test panes_left()

                    # The removal of the pane fails as well.
                    touch(script * ".keep")
                    failure = program_failure() do
                        start_program(scripted, ["true"]; session)
                    end
                    rm(script * ".keep")
                    @test failure isa CompositeException
                    causes = [cause.command for cause in failure.exceptions]
                    @test causes == ["start_program", "close"]
                    left = only(setdiff(panes_now(), entry))
                    native("kill-pane", "-t", left)
                    @test panes_left()

                    # The caller cancels while the creation has not returned.
                    touch(script * ".stall")
                    token = CancellationToken()
                    start = @async program_failure() do
                        start_program(scripted, ["true"]; session, timeout=60, cancel=token)
                    end
                    @test timedwait(() -> length(panes_now()) == 2, 30) === :ok
                    cancel!(token)
                    @test fetch(start) isa RequestCancelled
                    @test panes_left()
                    rm(script * ".stall")
                end
            end
        end

        @testset "a hook's own pane is not taken for the placeholder" begin
            # The hook opens a pane whose command repeats the name of the new
            # session or its start command. Then it prints, which spoils the
            # reply, or it goes on in silence until the caller has given up.
            mktempdir(; prefix="ltj-program-") do directory
                hook, gate = joinpath(directory, "hook"), joinpath(directory, "gate")
                opened = joinpath(directory, "opened")
                write(
                    hook,
                    """#!/bin/sh
$(repr(server.tmux)) -S $(repr(server.socket_path)) new-window -d -P \\
    -F '#{pane_id} #{pane_pid}' -t =keep: "echo watching \$1; sleep 60" > $opened.new
mv $opened.new $opened
[ -e $gate ] || echo opened
for i in \$(seq 300); do [ -e $gate ] || exit 0; sleep 0.1; done
""",
                )
                chmod(hook, 0o700)
                for copied in ("session_name", "pane_start_command"), slow in (false, true)
                    slow && touch(gate)
                    opens = "run-shell '$hook #{q:$copied}'"
                    native("set-hook", "-g", "after-new-session", opens)
                    token = CancellationToken()
                    start = @async program_failure() do
                        start_program(server, ["sleep", "300"]; timeout=60, cancel=token)
                    end
                    @test timedwait(() -> ispath(opened), 30) === :ok
                    slow && cancel!(token)
                    @test fetch(start) isa (slow ? RequestCancelled : CreationResponseError)
                    # The user's pane lives, and the new session is gone.
                    theirs = readchomp(opened)
                    id = String(first(split(theirs)))
                    format = "#{pane_id} #{pane_pid}"
                    @test theirs in native("list-panes", "-a", "-F", format)
                    @test panes_now() == [entry; id] && sessions_now() == ["keep"]
                    command = "#{pane_start_command}"
                    shown = native("display-message", "-p", "-t", "$id", command)
                    @test occursin("watching", join(shown)) &&
                          occursin("libtmux-program-", join(shown))
                    native("set-hook", "-gu", "after-new-session")
                    rm(gate; force=true)
                    rm(opened)
                    native("kill-pane", "-t", id)
                end
            end
            @test panes_now() == entry && sessions_now() == ["keep"]
        end

        @testset "a program that tmux cannot fork leaves no pane behind" begin
            # The server may have no more processes while it starts the program.
            # That limit does not hold for root, and not every system has the tool.
            limits =
                Sys.which("prlimit") !== nothing &&
                !success(pipeline(`prlimit --nproc=1: sh -c "true & wait"`; stderr=devnull))
            limits || @warn "the fork test needs prlimit and a user with a process limit"
            if limits
                tmux_server = only(native("display-message", "-p", "#{pid}"))
                shown = `prlimit --pid $tmux_server --nproc --noheadings --raw --output=SOFT`
                limit = readchomp(shown)
                forkless = """
                    case "\$*" in *respawn-pane*)
                        prlimit --pid $tmux_server --nproc=1:
                        "\$real" "\$@"
                        code=\$?
                        prlimit --pid $tmux_server --nproc=$limit:
                        exit "\$code" ;;
                    esac
                    """
                scripted_program(server, forkless) do scripted, script
                    for session in (nothing, keep)
                        failure = program_failure() do
                            start_program(scripted, ["true"]; session, timeout=30)
                        end
                        @test failure isa CommandError
                        @test occursin("fork failed", sprint(showerror, failure))
                        @test panes_now() == entry && sessions_now() == ["keep"]
                    end
                end
            end
        end

        @testset "the registry lists every command a program sends" begin
            mktempdir(; prefix="ltj-program-") do directory
                script, calls = joinpath(directory, "tmux"), joinpath(directory, "calls")
                write(
                    script,
                    """#!/bin/sh
printf '%s\\n' "\$@" >> $(repr(calls))
exec $(repr(server.tmux)) "\$@"
""",
                )
                chmod(script, 0o700)
                recorded = Server(socket_path=server.socket_path, tmux=script)
                for session in (nothing, keep)
                    program = start_program(recorded, ["sleep", "300"]; session)
                    kill(program)
                    @test fetch(program; timeout=30).termsignal == Base.SIGTERM
                    close(program)
                end
                lost = LibTmux._program_placeholder("libtmux-program-lost")
                native("new-window", "-d", "-t", "keep:", lost...)
                @test length(panes_now()) == 2
                LibTmux._program_abandon(recorded, "libtmux-program-lost")
                @test panes_now() == entry
                # A `;` separates commands, and the release check comes first.
                # Every operation with a target checks it with display-message.
                sent = readlines(calls)
                names = Set(sent[i+1] for i in findall(==(";"), sent))
                # tmux runs the last argument of an `if-shell` itself.
                for i in findall(==("if-shell"), sent)
                    sent[i+2] == "-t" && union!(names, first(split(sent[i+5]), 1))
                end
                listed = LibTmux._capability("program-owned").commands
                @test setdiff(names, ["display-message"]) ==
                      Set(command.command for command in listed)
            end
        end

        @testset "a cancelled run removes its program, a cancelled wait keeps it" begin
            token = CancellationToken()
            run = @async program_failure() do
                run_program(server, ["sleep", "300"]; timeout=60, cancel=token)
            end
            commands() = native("list-panes", "-a", "-F", "#{pane_current_command}")
            @test timedwait(() -> "sleep" in commands(), 30) === :ok
            cancel!(token)
            @test fetch(run) isa RequestCancelled
            @test panes_now() == entry && sessions_now() == ["keep"]
            with_program(server, ["sleep", "300"]) do program
                for call in (wait, fetch)
                    token = CancellationToken()
                    waiting = @async program_failure() do
                        call(program; timeout=60, cancel=token)
                    end
                    sleep(0.2)
                    cancel!(token)
                    @test fetch(waiting) isa RequestCancelled
                end
                kill(program)
                @test fetch(program; timeout=30).termsignal == Base.SIGTERM
            end
        end

        @testset "a pane that something else respawned is not the program" begin
            # The panes that hold something else in the end, which closing leaves.
            left = String[]
            # A program that exits is itself on every release: tmux 3.8
            # names no process for its dead pane, and that is not a loss.
            @test run_program(server, ["sh", "-c", "exit 7"]; timeout=30).exitcode == 7
            with_program(server, ["sleep", "300"]) do program
                id = string(program.pane.id)
                push!(left, id)
                fields = "#{pane_dead} #{pane_pid}"
                holds() = native("display-message", "-p", "-t", id, fields)
                started = holds()
                @test signals_reach(program)
                native("respawn-pane", "-k", "-t", id, "sleep", "200")
                @test !signals_reach(program)
                replacement = holds()
                @test startswith(only(replacement), "0 ") && replacement != started
                calls = (
                    () -> wait(program; timeout=3),
                    () -> fetch(program; timeout=3),
                    () -> kill(program),
                    () -> kill(program, Base.SIGKILL),
                )
                for call in calls
                    failure = program_failure(call)
                    @test failure isa ProgramLost && failure.reason === :replaced
                end
                # The replacement was not signalled.
                @test holds() == replacement
                # A replacement that has exited is told apart by its command,
                # also on tmux 3.8, which names no process for a dead pane.
                exited() = startswith(only(holds()), "1")
                native("respawn-pane", "-k", "-t", id, "sh", "-c", "exit 9")
                @test timedwait(exited, 30) === :ok
                failure = program_failure(() -> fetch(program; timeout=3))
                @test failure isa ProgramLost && failure.reason === :replaced
            end
            # A replacement that closed its terminal and runs on: tmux 3.8 names
            # no process for it, and the command is the only difference. The
            # program outlives the respawn here, and gets no signal either.
            mktempdir(; prefix="ltj-program-") do directory
                file, other = joinpath(directory, "program"), joinpath(directory, "other")
                stubborn = ["sh", "-c", "trap '' HUP; " * detached_argv("", "HUP")[3]]
                with_program(server, [stubborn; "sh"; file; directory]) do program
                    @test timedwait(() -> ispath(file), 30) === :ok
                    id = string(program.pane.id)
                    push!(left, id)
                    native("respawn-pane", "-k", "-t", id, detached_argv(other, "HUP")...)
                    @test timedwait(() -> ispath(other), 30) === :ok
                    for call in (() -> fetch(program; timeout=3), () -> kill(program))
                        failure = program_failure(call)
                        @test failure isa ProgramLost && failure.reason === :replaced
                    end
                    @test !signals_reach(program)
                    sleep(0.5)
                    @test still_runs(file) && still_runs(other)
                end
            end
            # A pane that was emptied after the exit: tmux 3.8 shows it like a
            # program that closed its terminal, and nothing of the exit.
            if LibTmux._version_at_least(release, "3.8")
                with_program(server, ["sh", "-c", "exit 7"]) do program
                    wait(program; timeout=30)
                    id = string(program.pane.id)
                    # On tmux 3.8 itself an emptied pane is removed as the program's.
                    release == "3.8" || push!(left, id)
                    native("respawn-pane", "-k", "-E", "-t", id)
                    for call in (() -> fetch(program; timeout=60), () -> kill(program))
                        failure = program_failure(call)
                        @test failure isa ProgramLost && failure.reason === :replaced
                    end
                    # Its process ID can belong to somebody else by now.
                    bystander = run(`sleep 300`; wait=false)
                    pid = getpid(bystander)
                    record = "$pid #{pane_start_command}"
                    native("set-option", "-p", "-F", "-t", id, "@libtmux-program", record)
                    setfield!(program, :_pid, Int(pid))
                    # Only tmux 3.8 itself leaves that to the signal's own check.
                    @test signals_reach(program) == (release == "3.8")
                    failure = program_failure(() -> kill(program, Base.SIGKILL))
                    @test failure isa ProgramLost && failure.reason === :replaced
                    @test timedwait(() -> process_exited(bystander), 1) === :timed_out
                    kill(bystander, Base.SIGKILL)
                end
                # One that was emptied while the program ran ended the program.
                # Only tmux 3.8 itself still reports that end.
                with_program(server, ["sleep", "300"]) do program
                    id = string(program.pane.id)
                    # On tmux 3.8 itself an emptied pane is removed as the program's.
                    release == "3.8" || push!(left, id)
                    native("respawn-pane", "-k", "-E", "-t", id)
                    ended = program_failure(() -> fetch(program; timeout=60))
                    if release == "3.8"
                        @test ended isa ProgramResult && ended.termsignal == 1
                    else
                        @test ended isa ProgramLost && ended.reason === :replaced
                    end
                end
            end
            # The same command again, already over: tmux 3.8 has nothing left
            # that tells it apart, which the ProgramLost docstring states.
            with_program(server, ["sh", "-c", "exit 7"]) do program
                wait(program; timeout=30)
                id = string(program.pane.id)
                native("respawn-pane", "-k", "-t", id)
                state() = native("display-message", "-p", "-t", id, "#{pane_dead}")
                @test timedwait(() -> state() == ["1"], 30) === :ok
                if LibTmux._version_at_least(release, "3.8")
                    @test fetch(program; timeout=30).exitcode == 7
                else
                    push!(left, id)
                    failure = program_failure(() -> fetch(program; timeout=30))
                    @test failure isa ProgramLost && failure.reason === :replaced
                end
            end
            @test Set(setdiff(panes_now(), entry)) == Set(left)
            foreach(id -> native("kill-pane", "-t", id), left)
            @test panes_now() == entry && sessions_now() == ["keep"]
        end

        @testset "a pane that holds something else is left alone" begin
            mktempdir(; prefix="ltj-program-") do directory
                count = 0
                fresh(kind) = joinpath(directory, kind * string(count += 1))
                runs(file) = ["sh", "-c", "echo \$\$ > \"\$1\"; exec sleep 60", "sh", file]
                shows(id, format) = native("display-message", "-p", "-t", id, format)
                ended(id) = shows(id, "#{pane_dead_status}") == ["9"]
                # Take the pane `id` as another client would, with a process that
                # runs, one that has closed its terminal too, or one that is over.
                function take(id, how="runs")
                    file = fresh("taken")
                    how == "ended" || touch(file)
                    argv = how == "runs" ? runs(file) : detached_argv(file, "HUP")
                    how == "ended" && (argv = ["sh", "-c", "exit 9"])
                    native("respawn-pane", "-k", "-t", id, argv...)
                    ready() = how == "ended" ? ended(id) : filesize(file) > 0
                    @test timedwait(ready, 30) === :ok
                    file
                end
                # The process is unharmed and its pane is there. Then end both.
                function unharmed(id, file)
                    sleep(0.2)
                    kept = id in panes_now()
                    kept &= ispath(file) ? still_runs(file) : ended(id)
                    native("kill-pane", "-t", id)
                    ispath(file) && rm(file)
                    kept && panes_now() == entry && sessions_now() == ["keep"]
                end
                new_pane() = only(setdiff(panes_now(), entry))

                for how in ("runs", "closed", "ended"), argv in (["sleep", "300"], ["true"])
                    program = start_program(server, argv; timeout=30)
                    argv == ["true"] && wait(program; timeout=30)
                    id = string(program.pane.id)
                    file = take(id, how)
                    @test close(program) === nothing && !isopen(program)
                    @test unharmed(id, file)
                end

                # A run whose pane is taken, and one that is then cancelled.
                for cancelled in (false, true)
                    token = CancellationToken()
                    run = @async program_failure() do
                        interval, cancel = cancelled ? 2 : 0.05, token
                        run_program(server, ["sleep", "300"]; interval, timeout=60, cancel)
                    end
                    sleeps() = native("list-panes", "-a", "-F", "#{pane_start_command}")
                    @test timedwait(() -> "sleep 300" in sleeps(), 30) === :ok
                    sleep(0.5)
                    id = new_pane()
                    file = take(id)
                    cancelled && cancel!(token)
                    failure = fetch(run)
                    @test cancelled ? failure isa RequestCancelled :
                          failure isa ProgramLost && failure.reason === :replaced
                    @test unharmed(id, file)
                end

                # A hook holds up a start until its pane was taken: after the
                # program was recorded, and the caller gives up, or while the
                # pane still holds the placeholder.
                for session in (nothing, keep), recorded in (true, false)
                    gate, started = fresh("gate"), fresh("started")
                    touch(gate)
                    hold = "run-shell 'while [ -e $gate ]; do sleep 0.1; done'"
                    created = session === nothing ? "after-new-session" : "after-new-window"
                    hook = recorded ? "after-set-option" : created
                    recorded && (hold = "if-shell -F '#{@libtmux-program}' \"$hold\"")
                    native("set-hook", "-g", hook, hold)
                    token = CancellationToken()
                    start = @async program_failure() do
                        start_program(server, runs(started); session, timeout=60, cancel=token)
                    end
                    ready() = recorded ? ispath(started) : length(panes_now()) == 2
                    @test timedwait(ready, 30) === :ok
                    id = new_pane()
                    file = take(id)
                    recorded && cancel!(token)
                    native("set-hook", "-gu", hook)
                    rm(gate)
                    failure = fetch(start)
                    @test recorded ? failure isa RequestCancelled :
                          failure isa CommandError &&
                          occursin("respawned the new pane", sprint(showerror, failure))
                    @test ispath(started) == recorded
                    @test unharmed(id, file)
                end
            end
            # The same command, run again and still running: only its process differs.
            program = start_program(server, ["sleep", "300"]; timeout=30)
            id = string(program.pane.id)
            native("respawn-pane", "-k", "-t", id)
            @test close(program) === nothing && id in panes_now()
            native("kill-pane", "-t", id)
            @test panes_now() == entry && sessions_now() == ["keep"]
        end

        @testset "a slow hook does not hold up a removal" begin
            # tmux 3.7 reports on a removed pane until the hooks before its end
            # have run. This one waits for the gate, 30 seconds at most.
            mktempdir(; prefix="ltj-program-") do directory
                gate = joinpath(directory, "gate")
                touch(gate)
                hold = "for i in \$(seq 300); do [ -e $gate ] && sleep 0.1; done"
                native("set-hook", "-g", "window-linked", "run-shell '$hold'")
                command = ["sh", "-c", "exit 7"]
                @test run_program(server, command; session=keep, timeout=60).exitcode == 7
                @test panes_now() == entry
                # A start that fails once its pane exists removes it as well.
                refuse = "case \"\$*\" in *respawn-pane*) exit 1 ;; esac"
                script = joinpath(directory, "tmux")
                write(script, "#!/bin/sh\n$refuse\nexec $(repr(server.tmux)) \"\$@\"\n")
                chmod(script, 0o700)
                refusing = Server(socket_path=server.socket_path, tmux=script)
                failure = program_failure() do
                    start_program(refusing, command; session=keep, timeout=60)
                end
                @test failure isa CommandError && failure.command == "start_program"
                @test panes_now() == entry
                native("set-hook", "-gu", "window-linked")
                rm(gate)
            end
        end

        @testset "a pane that something else removed is a named loss" begin
            for attached in (false, true)
                # With a client attached, tmux answers a read of a missing
                # pane for that client's pane, which is the caller's here.
                client = nothing
                if attached
                    client = attach_client(server.tmux, server.socket_path, "keep")
                    deadline = time() + 10
                    while isempty(native("list-clients")) && time() < deadline
                        sleep(0.1)
                    end
                    @test !isempty(native("list-clients"))
                end
                try
                    program = start_program(server, ["sleep", "300"])
                    native("kill-pane", "-t", string(program.pane.id))
                    calls = (
                        () -> wait(program; timeout=30),
                        () -> fetch(program; timeout=30),
                        () -> kill(program),
                    )
                    for call in calls
                        failure = program_failure(call)
                        @test failure isa ProgramLost && failure.reason === :pane_gone
                    end
                    # Nothing was signalled in the program's place.
                    @test native("list-panes", "-t", "keep", "-F", "#{pane_dead}") == ["0"]
                    @test close(program) === nothing && !isopen(program)
                    @test panes_now() == entry && sessions_now() == ["keep"]
                finally
                    client === nothing || close(client)
                end
            end
        end
    end
end

@testset "a server that is gone is a named loss" begin
    program_server() do server, keep, native
        program_supported || return nothing
        program = start_program(server, ["sleep", "300"])
        native("kill-server")
        for call in (() -> wait(program; timeout=30), () -> kill(program))
            failure = program_failure(call)
            @test failure isa ProgramLost && failure.reason === :server_gone
        end
        @test close(program) === nothing && !isopen(program)
    end
end

@testset "a program can be all that a server holds" begin
    program_server() do server, keep, native
        program_supported || return nothing
        # The server outlives its last session, and then tmux has no current
        # target to look for a pane from.
        native("set-option", "-s", "exit-empty", "off")
        program = start_program(server, ["sh", "-c", "exit 7"]; timeout=30)
        native("kill-session", "-t", "keep")
        @test fetch(program; timeout=30).exitcode == 7
        @test close(program) === nothing && isempty(native("list-sessions"))
        program = start_program(server, ["sleep", "300"]; timeout=30)
        native("kill-pane", "-t", string(program.pane.id))
        for call in (() -> wait(program), () -> fetch(program), () -> kill(program))
            failure = program_failure(call)
            @test failure isa ProgramLost && failure.reason === :pane_gone
        end
        @test close(program) === nothing && !isopen(program)
        # Here the removal ends the server as well.
        program = start_program(server, ["sleep", "300"]; timeout=30)
        native("set-option", "-s", "exit-empty", "on")
        @test close(program) === nothing && !isopen(program)
    end
end
