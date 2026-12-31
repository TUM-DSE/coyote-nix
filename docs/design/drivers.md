# Driver variants

Coyote has one legacy driver, `coyote_driver`, and one isolated driver per platform: `coyote_driver_ultrascale_plus` and `coyote_driver_versal`. The flake builds the isolated one by default. Their module names differ, so a host with a U280 and a V80 can load one of each.

The isolated drivers name their device nodes `/dev/coyote_<family>_fpga_<board>_*` instead of `/dev/coyote_fpga_<board>_*`. Device indices count per module.

A Coyote host library from `develop` picks the namespace from the existing nodes and works with either driver. Older libraries with namespace support need `COYOTE_DEVICE_PREFIX=coyote_ultrascale_plus_fpga` or `coyote_versal_fpga`. Libraries without it work only with the legacy driver. `reconfigure-app` uses the library of `mkTools`' `coyoteRoot`, so that source needs namespace support too.

The flake builds the driver from the same Coyote as the images. Pass `driverSource` to build it from another source.

Package identity comes from the variant, not from a file name. A package holds exactly one root `.ko`, and the tools refuse anything ambiguous.
