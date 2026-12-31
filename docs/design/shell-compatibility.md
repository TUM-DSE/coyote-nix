# Shell compatibility

An app partial works only in the exact shell it was linked against. coyote-nix ties each app to one shell derivation and records IDs to check at load time.

## One shell, one store path

`mkCoyoteAppPackage` takes the shell derivation. It passes the same store path to Coyote as `SHELL_PATH`. Before each stage it checks that the shell has `export.cmake`, `shell_routed_locked.dcp`, valid metadata and matching artifact hashes. The app must use the shell's Coyote source. The only exception is a [verified source delta](source-delta.md).

## IDs

The shell's `metadata/compatibility-id` is a SHA-256 over the board, the FPGA architecture, the exact Xilinx version, and the hashes of `export.cmake` and `shell_routed_locked.dcp`.

The app's `metadata/application-id` binds that ID to the hash of the app's artifact manifest. The app also has `metadata/shell-compatibility-id`. A loader can compare it with the active shell's `compatibility-id` before loading a partial.

## Link checks

At link time, the app stage opens the locked shell and records each app partition's pins, locations and pblock. It records them again after linking. It also fingerprints every fixed placement and route outside the app regions, before and after. The results are in:

- `reports/config_0/app_link_partition_pins_c0.json`
- `reports/config_0/app_link_integrity_c0.json` (bound to the hashes of the shell's `export.cmake` and checkpoint)

Missing or malformed evidence fails the build. A changed boundary or moved static logic is a warning by default. `-DREQUIRE_PR_VERIFY:BOOL=ON` makes it a failure.

## Interface metadata

`metadata/shell.json` describes what the shell offers to apps: `applicationTopology` (regions, streams, AXI width), `residentService`, `peerTransport` and `coprocessor`. Older exports get the optional ones as disabled. The metadata describes the interface; it does not prove that it works on hardware.
