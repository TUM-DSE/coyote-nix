{ pkgs }:
let
  mkLayout = import ../lib/mkCoyoteRegionLayout.nix;
  region = index: {
    ranges = [ "SLICE_X${toString (index * 20)}Y0:SLICE_X${toString (index * 20 + 19)}Y95" ];
    clockRanges = [ "BUFGCE_DIV_X${toString index}Y0:BUFGCE_DIV_X${toString index}Y3" ];
    nocHighIds = {
      min = index * 4;
      max = index * 4 + 3;
    };
  };
  make =
    regions:
    mkLayout {
      inherit pkgs regions;
      board = "v80";
    };
  accepts = regions: (builtins.tryEval (builtins.deepSeq (make regions).description true)).success;
  layout = make [
    (region 0)
    (region 1)
    (region 2)
  ];
  invalid = [
    [ ]
    (builtins.genList region 16)
    [
      (region 0)
      (region 0)
    ]
    [ ((region 0) // { ranges = [ "SLICE_X5Y0:SLICE_X1Y95" ]; }) ]
    [ ((region 0) // { ranges = [ "SLICE_X0Y0:RAMB36_X1Y95" ]; }) ]
    [ ((region 0) // { ranges = [ "SLICE_X0Y0:SLICE_X1Y95}; exit 0" ]; }) ]
    [ ((region 0) // { ranges = "SLICE_X0Y0:SLICE_X1Y95"; }) ]
    [ ((region 0) // { ranges = [ "RAMB36_X0Y0:RAMB36_X1Y95" ]; }) ]
    [ ((region 0) // { clockRanges = [ "SLICE_X0Y0:SLICE_X1Y95" ]; }) ]
    [
      (
        (region 0)
        // {
          nocHighIds = {
            min = 5;
            max = 4;
          };
        }
      )
    ]
    [
      (
        (region 0)
        // {
          nocHighIds = {
            min = 0;
            max = 64;
          };
        }
      )
    ]
    [
      (region 0)
      (
        (region 1)
        // {
          nocHighIds = {
            min = 3;
            max = 7;
          };
        }
      )
    ]
    [
      (region 0)
      ((region 1) // { clockRanges = (region 0).clockRanges; })
    ]
    [ ((region 0) // { range = [ ]; }) ]
    [ "invalid" ]
  ];
in
assert accepts [ (region 0) ];
assert accepts (builtins.genList region 5);
assert builtins.all (value: !accepts value) invalid;
assert
  layout.topology == {
    configurations = 1;
    regions = 3;
  };
pkgs.runCommand "coyote-region-layout-check"
  {
    nativeBuildInputs = [
      pkgs.tcl
      pkgs.python3
    ];
    manifest = layout.manifest;
    floorplan = layout.floorplan;
  }
  ''
    python3 - <<'PY'
    import json, os
    data = json.load(open(os.environ["manifest"]))
    assert data["topology"]["regions"] == len(data["regions"]) == 3
    assert [r["region"] for r in data["regions"]] == list(range(3))
    PY
    tclsh ${./region-layout.tcl}
    touch "$out"
  ''
