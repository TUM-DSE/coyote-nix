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
    regions: staticFloorplanStrategy:
    mkLayout {
      inherit pkgs regions staticFloorplanStrategy;
      board = "v80";
    };
  accepts =
    regions: (builtins.tryEval (builtins.deepSeq (make regions "default").description true)).success;
  layout = make [
    (region 0)
    (region 1)
    (region 2)
  ] "default";
  slr0Layout = make [ (region 0) ] "slr0-only";
  clockRegion = "CLOCKREGION_X2Y5:CLOCKREGION_X3Y7";
  clockRegionLayout = make [
    (
      (region 0)
      // {
        clockRanges = [ ];
        clockRegionRanges = [ clockRegion ];
      }
    )
  ] "default";
  rejectsUnknownStaticFloorplan =
    !(builtins.tryEval (builtins.deepSeq (make [ (region 0) ] "invalid").description true)).success;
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
    [ ((region 0) // { clockRegionRanges = [ "SLICE_X0Y0:SLICE_X1Y95" ]; }) ]
    [ ((region 0) // { clockRegionRanges = [ "CLOCKREGION_X3Y7:CLOCKREGION_X2Y5" ]; }) ]
    [ ((region 0) // { clockRegionRanges = [ "CLOCKREGION_X2Y4:CLOCKREGION_X3Y5" ]; }) ]
    [ ((region 0) // { clockRegionRanges = "CLOCKREGION_X2Y5:CLOCKREGION_X3Y7"; }) ]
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
    [
      ((region 0) // { clockRegionRanges = [ "CLOCKREGION_X2Y5:CLOCKREGION_X3Y7" ]; })
      ((region 1) // { clockRegionRanges = [ "CLOCKREGION_X2Y5:CLOCKREGION_X3Y7" ]; })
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
assert layout.description.staticFloorplanStrategy == "default";
assert
  !(builtins.any (
    flag: builtins.match ".*V80_STATIC_FLOORPLAN_STRATEGY.*" flag != null
  ) layout.cmakeFlags);
assert slr0Layout.description.staticFloorplanStrategy == "slr0-only";
assert
  clockRegionLayout.description.regions == [
    {
      region = 0;
      ranges = (region 0).ranges;
      clockRanges = [ ];
      clockRegionRanges = [ clockRegion ];
      nocHighIds = (region 0).nocHighIds;
    }
  ];
assert builtins.elem "-DV80_STATIC_FLOORPLAN_STRATEGY:STRING=slr0-only" slr0Layout.cmakeFlags;
assert rejectsUnknownStaticFloorplan;
pkgs.runCommand "coyote-region-layout-check"
  {
    nativeBuildInputs = [
      pkgs.tcl
      pkgs.python3
    ];
    manifest = layout.manifest;
    floorplan = layout.floorplan;
    clockRegionManifest = clockRegionLayout.manifest;
    clockRegionFloorplan = clockRegionLayout.floorplan;
  }
  ''
    python3 - <<'PY'
    import json, os
    data = json.load(open(os.environ["manifest"]))
    assert data["topology"]["regions"] == len(data["regions"]) == 3
    assert [r["region"] for r in data["regions"]] == list(range(3))
    clock_regions = json.load(open(os.environ["clockRegionManifest"]))
    assert clock_regions["regions"][0]["clockRegionRanges"] == ["CLOCKREGION_X2Y5:CLOCKREGION_X3Y7"]
    PY
    tclsh ${./region-layout.tcl}
    tclsh ${./region-layout-clock-regions.tcl}
    touch "$out"
  ''
