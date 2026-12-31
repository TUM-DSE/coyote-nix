# Boards

The board tools reset PCIe, program FPGAs and load kernel modules on shared hosts. They check before they change anything, and they stop rather than guess.

## Claims

A tool claims the board with fpgahog before any hardware step. It uses a claim you already hold and leaves it alone. Otherwise `deploy-hw` makes one, keeps it on success and releases it on failure. If someone else holds the board, the tool stops and names them.

## deploy-hw

`deploy-hw` runs `unload-driver`, `hot-reset`, `program-cli`, `hot-reset`, `set-hugepages` and `insert-driver`. It rejects anything but a full image before it unloads anything. It keeps the root port awake from the first reset until the driver is loaded.

## Driver checks

The module must match the running kernel. `insert-driver` also checks the module's name and PCI IDs against the endpoint, so it catches a driver for the wrong platform. `unload-driver` removes only the endpoint's own Coyote driver.

The isolated drivers (`coyote_driver_ultrascale_plus`, `coyote_driver_versal`) have their own module and device names, so one host can run a U280 and a V80.

## PCIe checks

`hot-reset` needs a port with only this FPGA below it. It rescans only that bus. After a rescan, Linux may bind any matching driver. So the tools record the drivers of the host's other FPGAs first, and stop if any binding changed.
