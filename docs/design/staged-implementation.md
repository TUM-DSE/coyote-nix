# Staged implementation

Coyote's own flow runs a build in one Vivado session, so a late failure throws away hours of work. coyote-nix makes each Vivado phase its own derivation. A stage copies its input checkpoint, runs one Coyote `physical_stage` phase and installs the next checkpoint. A failure keeps every earlier stage, and a changed directive rebuilds only the stages after it.

## Shell

```text
residentShellSynthesis -> synth -> link -> opt -> place -> route -> validate -> validationGate
  -> dynamic (configuration 0) -> image
```

`residentShellSynthesis` synthesizes the shell alone. `synth` adds the seed app. The static checkpoint enters at link time.

- **U280.** The outer shell is placed and routed first. Then nested DFX implements configuration 0 inside it (`dynamic`, `finalize`). The image has the full bitstream, the shell partial and the seed app partial.
- **V80.** Versal has no nested DFX. The shell flow implements configuration 0 directly, and there is no shell partial. `EN_SHELL_PBLOCK` is 0.

The seed app only makes the shell routable. With `greyboxApplications` (on in `mkCoyoteShell`), it becomes a grey box after linking, so every port gets a partition pin and later apps can use every interface.

## App

```text
[elaboration] -> synth -> link -> opt -> place -> route -> validate -> validationGate -> image
```

The app links against the shell's `shell_routed_locked.dcp`, and only the app regions are placed and routed. The U280 always runs `elaboration` first (project generation and RTL elaboration). On the V80 it is optional and also synthesizes block designs, so it costs more.

## Tool limits

- With Vivado 2023.2 on the U280, opt and place are one stage. Vivado crashes when it writes the linked nested-DFX design right after `opt_design`.
- Vivado 2025.1 crashes routing V80 designs with a reconfigurable partition on several threads. V80 routing uses one thread.
- The staged flow builds one configuration. Several regions work on the V80, up to 15. Projects with more configurations use [`mkCoyoteBoardPackages`](../reference/board-packages.md#mkcoyoteboardpackages).

## Side branches

The timing checks, the U280 incremental branch and the placement portfolio branch off the main stages. The images never depend on them. See [validation and timing](validation.md#early-timing-checks).
