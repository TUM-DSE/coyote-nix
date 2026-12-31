# Board deployment

The board tools reset PCIe, program FPGAs and load kernel modules on shared hosts. They check before they change anything, and they stop rather than guess.

## deploy-hw

```sh
unload-driver
hot-reset
program-cli image.bit|image.pdi
hot-reset
set-hugepages
insert-driver driver.ko image.bit|image.pdi
```

`deploy-hw` programs full images only and needs an explicit path. It rejects other image kinds, such as U280 app `.bin` files, before it unloads anything. From the first reset until the driver is loaded, it holds the board's root port active (`power/control=on`), then restores the old value. A suspended port reads `ffff` for the endpoint, which can then vanish or lose its BARs.

## Claims

The board is claimed with fpgahog before any hardware step. A claim you already hold is used and left alone. Otherwise `deploy-hw` makes one, keeps it on success and releases it on failure or a signal. Each tool releases only the claim made with its own token. If someone else holds the board or the host, the tool stops and names them.

Enforcement of a claim needs the driver's device nodes. `deploy-hw` verifies it after loading the driver. With `--no-driver`, run `sudo fpgahog reservation verify --bdf <bdf>` after `insert-driver`. A crash or power loss cannot clean up; use the printed release command. Root can bypass a claim.

## Driver checks

The module's kernel release must match the running kernel. Otherwise the tools stop and print the module, the running and configured kernels, and the fixes. `insert-driver` also checks the module's name and PCI aliases against the endpoint, so a module for the wrong platform is caught even with the same file name. It refuses a driver that is already loaded. `unload-driver` removes only the endpoint's own Coyote driver, and only if it serves no other endpoint.

## PCIe checks

`hot-reset` needs a port with only this FPGA below it, all functions unbound. It rescans only that bus, never the whole host, and never resets twice.

After a rescan, Linux binds any loaded driver whose IDs match, so another user's driver could take the board. The tools record the bindings of the host's other FPGAs first. After every rescan the endpoint must be unbound or bound to the Coyote driver being loaded, and the other bindings must be unchanged. Otherwise the tool stops and leaves every binding as it is. A root port from the board facts must be the endpoint's parent, or the tools stop.
