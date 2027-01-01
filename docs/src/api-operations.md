# Pane and window operations

Create and select entities, send input, capture output, and change window
topology. Mutation uses live entity references; the [ownership
guide](ownership.md) describes target validation and command completion.

## Creation and selection

```@autodocs
Modules = [LibTmux]
Pages = ["src/operations.jl", "src/control_operations.jl"]
Private = false
Order = [:module, :type, :function]
```

## Owned programs

Run a program from an argv vector in a pane the call creates, and read how it
ended. [`run_program`](@ref) does the whole run; [`start_program`](@ref) returns
a [`Program`](@ref) for a program that needs input or a look at its screen while
it runs, and [`with_program`](@ref) closes that handle after a block. A
`Program` takes `wait`, `fetch`, `kill` and `close`; the first three raise
[`ProgramLost`](@ref) when the pane is gone or no longer holds the program, and
`close` leaves a pane that holds something else. When only the removal of the
pane fails, [`ProgramCleanupError`](@ref) keeps what the block or the run
returned. No shell reads the argv, and the exit status comes from the pane tmux
keeps. The three calls need tmux 3.7 or newer: an older daemon raises
`UnsupportedCapability` before any pane exists. The end of a program's output
can be missing when the program exits right after writing, as seen on tmux 3.7,
3.7c and 3.8, while the exit status and signal are exact; the
[compatibility page](compatibility.md) links the tmux source.

```@autodocs
Modules = [LibTmux]
Pages = ["src/program.jl"]
Private = false
Order = [:module, :type, :function]
```

## Pane input, capture, and paste buffers

`BufferRef(identity, BufferID(name))` binds a buffer name to an observed
[`ServerIdentity`](@ref). Prefer the reference returned by [`load_buffer`](@ref)
or [`BufferInfo`](@ref). Loading transfers ownership to the caller; listing
returns borrowed references and does not reserve a buffer against replacement.

```@raw html
<p>Included source: <a href="../source/src/pane_io.jl.html#L16">buffer reference alias</a>.</p>
```

```@autodocs
Modules = [LibTmux]
Pages = ["src/pane_io.jl", "src/control_buffers.jl"]
Private = false
Order = [:module, :type, :function]
```

## Topology and client focus

```@autodocs
Modules = [LibTmux]
Pages = ["src/topology.jl", "src/control_topology.jl", "src/control_clients.jl"]
Private = false
Order = [:module, :type, :function]
```
