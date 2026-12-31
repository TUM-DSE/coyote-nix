# Validation and timing

## What validate checks

The `validate` stage checks complete routing and bitstream DRC, and reports timing. It writes `validation.json` with `outcome` (`accepted` or `rejected`) and `reasons`. The image keeps it in `metadata/validation.json`.

By default a timing miss does not reject a build: the image is written and records the miss. `implementation.enforceTiming = true` makes it a rejection. The metadata records `timingPolicy` (`warn` or `enforce`).

## strict

`strict` decides what a rejection does:

- `strict = false` (default): `validationGate` prints a warning and the build goes on.
- `strict = true`: `validationGate` fails, and nothing after it builds.

`strict` also sets the default Vivado-log timing check of the other stages, which matters for the one-piece board flow. An explicit `-DEN_TIMING_CHECK=OFF` keeps a routed, DRC-clean checkpoint that misses timing; it does not change constraints or hide reports.

Some failures are always fatal: Vivado errors, unrouted nets, DRC errors, image write errors, and missing or wrong shell evidence at app link time.

## Early timing checks

Two optional stages predict timing before the full implementation. They are advice. The images never depend on them.

- **Synthesis analysis** (`synthesisAnalysis.enable`) reads the synthesized shell and estimates setup slack. A negative estimate is an early warning. A positive estimate says nothing about placement or congestion. It starts from `residentShellSynthesis`, so changing the policy does not repeat synthesis.
- **Timing oracle** links the design, optimizes it, optionally places it quickly, and reads Vivado's QoR assessment (RQA, 1 to 5). The V80 assesses the linked configuration 0. The U280 assesses the linked shell before nested DFX. Set thresholds per board family.

Each gives `PASS`, `MARGINAL` or `FAIL`. The analysis stages always succeed and keep their reports. The gates (`synthesisGate`, `timingGate`) fail on `FAIL`. Build the analysis stage first if you want its reports after a failing gate.
