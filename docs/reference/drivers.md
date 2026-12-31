# Drivers

The flake builds the Coyote kernel driver from its `coyote` input, the same Coyote as the images. `lib.defaultDriverSource` and `lib.defaultDriverRevision` name it. See [driver variants](../design/drivers.md) for module and device names. Below, `xilinx` is the site's `mkXilinxContext` result.

## mkCoyoteDriverPackage

```nix
coyote-nix.lib.mkCoyoteDriverPackage {
  inherit pkgs coyoteRoot;
  pname = "coyote-driver-versal-rose";
  targetPlatform = "versal";
  driverKernel = xilinx.driverKernels.rose;
}
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs`, `coyoteRoot` | required | |
| `pname` | required | |
| `targetPlatform` | required | `"ultrascale_plus"` or `"versal"` |
| `driverKernel` | required | the host's kernel package |
| `driverSource` | `coyoteRoot` | driver source |
| `driverVariant` | flake: `targetPlatform`; `./lib`: `"legacy"` | `"legacy"`, `"ultrascale_plus"` or `"versal"`; must match `targetPlatform` unless legacy |
| `hostName` | `"unknown"` | recorded in the package |
| `extraMakeFlags`, `extraAttrs`, `version` | | |

Output: `<module>.ko` at the root and under `lib/modules/<kernel>/extra/`, and `share/coyote/driver-identity.json`. The package attributes `driverVariant`, `moduleName` and `targetPlatform` hold the same values.

| Variant | Module |
| --- | --- |
| `legacy` | `coyote_driver` |
| `ultrascale_plus` | `coyote_driver_ultrascale_plus` |
| `versal` | `coyote_driver_versal` |

## mkCoyoteDriverPackages

Builds the driver for every host kernel and target platform:

```nix
coyote-nix.lib.mkCoyoteDriverPackages {
  inherit pkgs coyoteRoot;
  driverKernels = xilinx.driverKernels;
  targetPlatforms = xilinx.targetPlatforms;
}
```

Packages are named `coyote-driver-<targetPlatform>-<hostName>`. Optional: `hostNames`, `pnamePrefix`, `packageName` (a function of `{ targetPlatform, hostName }`), `driverSource`, `driverVariant` (a string or a function of `{ hostName, targetPlatform }`), `extraMakeFlags`, `extraAttrs`, `version`.

## mkCoyoteDriverChecks

Device-free checks of a driver source against one kernel:

```nix
coyote-nix.lib.mkCoyoteDriverChecks {
  inherit pkgs coyoteRoot;
  driverKernel = xilinx.driverKernels.rose;
  hostName = "rose";
}
```

| Attribute | Meaning |
| --- | --- |
| `namespace` | runs Coyote's `tests/device_namespace_test.py` (device naming, under ASan and UBSan) |
| `modules` | builds all four modules and runs `tests/driver_variant_test.py` (identities, aliases, symbols, vermagic) |
| `drivers.<platform>-<variant>` | the four driver packages |

`nix build .#coyote-driver-qualification` runs both against nixpkgs' default kernel. To try an unpublished driver branch:

```sh
nix build .#coyote-driver-qualification --no-write-lock-file \
  --override-input coyote "git+file://$PWD/../Coyote?ref=my-driver-branch"
```
