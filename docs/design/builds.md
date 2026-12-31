# Builds

## Stages

Each Vivado phase is its own derivation. A failure keeps the earlier stages, and a changed directive rebuilds only the later ones.

```text
shell: residentShellSynthesis -> synth -> link -> opt -> place -> route -> validate -> dynamic -> image
app:   [elaboration] -> synth -> link -> opt -> place -> route -> validate -> image
```

The shell's seed app only makes the shell routable. On the U280, nested DFX implements it inside the routed shell. An app links against the shell's `shell_routed_locked.dcp`, and only the app regions are placed and routed.

Vivado bugs make U280 opt and place one stage, and V80 routing single-threaded. The staged flow builds one configuration. Use [`mkCoyoteBoardPackages`](../reference/board-packages.md#mkcoyoteboardpackages) for more.

## Validation

The `validate` stage checks complete routing and bitstream DRC, and reports timing. It writes `metadata/validation.json` with `outcome` (`accepted` or `rejected`) and `reasons`. A timing miss rejects a build only with `implementation.enforceTiming`.

With `strict = false` (the default), a rejected build prints a warning and still writes its images. With `strict = true`, it fails.

## Shell compatibility

An app partial works only in the shell it was linked against. The shell's `metadata/compatibility-id` hashes the board, the Xilinx version, `export.cmake` and the locked checkpoint. The app records it in `metadata/shell-compatibility-id`, so a loader can compare it with the running shell.

At link time, the app checks that the partition pins and everything outside its regions stay as they were. A change is a warning. `-DREQUIRE_PR_VERIFY:BOOL=ON` makes it an error.
