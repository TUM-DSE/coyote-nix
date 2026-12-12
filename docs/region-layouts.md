# Configurable V80 application regions

`lib.mkCoyoteRegionLayout` describes physical application envelopes for any
Coyote consumer. Region count is the length of the ordered `regions` list;
region indices and bitstreams are location-specific. There are no built-in
application families, size classes, or resource-to-location heuristics.

```nix
layout = coyote-nix.lib.mkCoyoteRegionLayout {
  inherit pkgs;
  board = "v80";
  regions = [
    {
      ranges = [ "SLICE_X84Y620:SLICE_X123Y715" ];
      clockRanges = [ "BUFGCE_DIV_X2Y0:BUFGCE_DIV_X2Y3" ];
      nocHighIds = { min = 6; max = 7; };
    }
    # Further independently sized physical regions, with disjoint resources.
  ];
};
```

This abbreviated example illustrates the API, **not a qualified floorplan**.
Include every required RAM, DSP, URAM and other supported site envelope in
`ranges`; LUT count alone does not establish that an application fits. Use
native device reports to choose coordinates and clock resources. The current
interface supports one complete configuration with 1–15 V80 regions.

Pass `layout.cmakeFlags` to both shell and application package constructors,
`layout.topology` as `implementation.topology`, and retain `layout.description`
in caller provenance. Your CMake project must honor the supplied `N_REGIONS`
and `FPLAN_PATH` and register one application per region. The generated flags
also enable `VALIDATE_REGION_LAYOUT` for native linked-device reports and
warnings; strict layout failure is opt-in.
Its default can
remain the existing one-region layout when these flags are absent. An
application configuration supplies all regions against the shell's exact
locked checkpoint; this API does not provide relocation or target-only
replacement against independently chosen sibling images.

`layout.floorplan` is the generated XDC and `layout.manifest` is its JSON
physical-description companion. `ranges` describes the primary fabric;
optional `clockRanges` reserves divider sites in the parent RP and creates a
primary-fabric child pblock, without assigning clock primitives to that child.
Optional `nocHighIds` is an inclusive namespace reservation, not bandwidth.

Evaluation rejects unsupported boards/counts/resources, malformed or reversed
rectangles, unknown fields, inter-region overlap in the same site coordinate
space, overlapping divider reservations and overlapping NoC high-ID intervals.
Device legality, alternate-site aliases, snapping, actual routing footprints,
clock isolation, capacity and timing require native linked-design validation.
No coordinate declaration is a capacity or timing guarantee. Native layout,
DFX, setup/hold and PR compatibility checks produce reports and warnings by
default; strict failure is opt-in. Vivado's own hard errors, including unrouted
nets, bitstream DRC errors and image-write failures, remain fatal.
