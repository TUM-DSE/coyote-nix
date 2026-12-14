# Physical application envelopes, independent of the consumer and application.
{
  pkgs,
  board,
  regions,
  staticFloorplanStrategy ? "default",
  name ? "coyote-region-layout",
}:
let
  lib = pkgs.lib;
  fail = message: throw "coyote-nix: region layout: ${message}";
  allowedResources = [
    "SLICE"
    "RAMB18"
    "RAMB36"
    "DSP"
    "DSP58_CPLX"
    "URAM288"
    "URAM_CAS_DLY"
    "BUFGCE_DIV"
    "CLOCKREGION"
  ];
  parseRange =
    value:
    let
      match =
        if builtins.isString value then
          builtins.match "([A-Z][A-Z0-9_]*)_X([0-9]+)Y([0-9]+):([A-Z][A-Z0-9_]*)_X([0-9]+)Y([0-9]+)" value
        else
          null;
      at = builtins.elemAt match;
      resource = at 0;
      x0 = lib.toInt (at 1);
      y0 = lib.toInt (at 2);
      x1 = lib.toInt (at 4);
      y1 = lib.toInt (at 5);
    in
    if match == null then
      fail "expected an explicit site rectangle, got ${builtins.toJSON value}"
    else if resource != at 3 || !(builtins.elem resource allowedResources) then
      fail "unsupported or inconsistent site resource in ${value}"
    else if x0 > x1 || y0 > y1 then
      fail "reversed rectangle ${value}"
    else
      {
        inherit
          value
          resource
          x0
          y0
          x1
          y1
          ;
      };
  overlaps =
    a: b: a.resource == b.resource && a.x0 <= b.x1 && b.x0 <= a.x1 && a.y0 <= b.y1 && b.y0 <= a.y1;
  indexed = lib.imap0 (
    index: region:
    let
      unknown = builtins.filter (
        key:
        !(builtins.elem key [
          "ranges"
          "clockRanges"
          "clockRegionRanges"
          "nocHighIds"
        ])
      ) (builtins.attrNames region);
      ranges = map parseRange (region.ranges or [ ]);
      clocks = map parseRange (region.clockRanges or [ ]);
      clockRegionRanges = map parseRange (region.clockRegionRanges or [ ]);
      clockRegionSlrs = lib.unique (
        map (
          range:
          if range.y0 <= 4 then
            0
          else if range.y0 <= 7 then
            1
          else if range.y0 <= 11 then
            2
          else
            null
        ) clockRegionRanges
      );
      ids = region.nocHighIds or null;
      checkedIds =
        if ids == null then
          null
        else if
          !builtins.isAttrs ids
          ||
            builtins.attrNames ids != [
              "max"
              "min"
            ]
        then
          fail "region ${toString index} nocHighIds requires min and max"
        else if
          !builtins.isInt ids.min
          || !builtins.isInt ids.max
          || ids.min < 0
          || ids.max > 63
          || ids.min > ids.max
        then
          fail "region ${toString index} NoC high IDs must be an inclusive interval within 0..63"
        else
          ids;
    in
    if !builtins.isAttrs region then
      fail "each region must be an attribute set"
    else if unknown != [ ] then
      fail "unknown region fields: ${lib.concatStringsSep ", " unknown}"
    else if
      !builtins.isList (region.ranges or null)
      || !builtins.isList (region.clockRanges or [ ])
      || !builtins.isList (region.clockRegionRanges or [ ])
    then
      fail "region ranges must be lists"
    else if ranges == [ ] || !(builtins.any (range: range.resource == "SLICE") ranges) then
      fail "region ${toString index} requires a SLICE envelope"
    else if
      builtins.any (range: range.resource == "BUFGCE_DIV" || range.resource == "CLOCKREGION") ranges
    then
      fail "divider reservations and clock-region envelopes belong in their dedicated fields"
    else if builtins.any (range: range.resource != "BUFGCE_DIV") clocks then
      fail "divider reservations belong only in clockRanges"
    else if builtins.any (range: range.resource != "CLOCKREGION") clockRegionRanges then
      fail "clockRegionRanges must contain only CLOCKREGION rectangles"
    else if
      builtins.any (
        range:
        range.y1 > 11
        || range.y0 > 11
        || range.y0 <= 4 && range.y1 > 4
        || range.y0 <= 7 && range.y1 > 7
        || range.y0 <= 11 && range.y1 > 11
      ) clockRegionRanges
    then
      fail "clock-region envelopes must remain within one V80 SLR row band (0..4, 5..7, or 8..11)"
    else if builtins.length clockRegionSlrs > 1 then
      fail "all clockRegionRanges for a region must remain within one SLR"
    else
      {
        inherit
          index
          ranges
          clocks
          clockRegionRanges
          ;
        nocHighIds = checkedIds;
      }
  ) regions;
  pairs =
    list:
    lib.concatMap (a: map (b: { inherit a b; }) (builtins.filter (b: b.index > a.index) list)) list;
  regionPairs = pairs indexed;
  rangeConflicts = builtins.any (
    pair:
    builtins.any (
      a: builtins.any (b: overlaps a b) (pair.b.ranges ++ pair.b.clocks ++ pair.b.clockRegionRanges)
    ) (pair.a.ranges ++ pair.a.clocks ++ pair.a.clockRegionRanges)
  ) regionPairs;
  idConflicts = builtins.any (
    pair:
    pair.a.nocHighIds != null
    && pair.b.nocHighIds != null
    && pair.a.nocHighIds.min <= pair.b.nocHighIds.max
    && pair.b.nocHighIds.min <= pair.a.nocHighIds.max
  ) regionPairs;
  checkedStaticFloorplanStrategy =
    if
      builtins.elem staticFloorplanStrategy [
        "default"
        "slr0-only"
      ]
    then
      staticFloorplanStrategy
    else
      fail "staticFloorplanStrategy must be default or slr0-only";
  checked =
    if board != "v80" then
      fail "only V80 layouts are supported"
    else if !builtins.isList regions || regions == [ ] || builtins.length regions > 15 then
      fail "V80 requires between 1 and 15 application regions"
    else if rangeConflicts then
      fail "application region site or clock-region rectangles overlap"
    else if idConflicts then
      fail "application region NoC high-ID namespaces overlap"
    else
      indexed;
  rangeText = ranges: lib.concatStringsSep " " (map (range: range.value) ranges);
  render =
    region:
    let
      id = toString region.index;
      pblock = "pblock_inst_user_wrapper_${id}";
      cell = "inst_shell/inst_dynamic/inst_user_wrapper_${id}";
    in
    ''
      create_pblock ${pblock}
      add_cells_to_pblock [get_pblocks ${pblock}] [get_cells ${cell}]
      resize_pblock [get_pblocks ${pblock}] -add {${
        rangeText (region.ranges ++ region.clocks ++ region.clockRegionRanges)
      }}
      set_property SNAPPING_MODE ON [get_pblocks ${pblock}]
      set_property IS_SOFT FALSE [get_pblocks ${pblock}]
    ''
    + lib.optionalString (region.nocHighIds != null) ''
      set_property NOC_HIGH_ID_MIN ${toString region.nocHighIds.min} [get_pblocks ${pblock}]
      set_property NOC_HIGH_ID_MAX ${toString region.nocHighIds.max} [get_pblocks ${pblock}]
    ''
    + lib.optionalString (region.clocks != [ ]) ''
      create_pblock ${pblock}_primary
      set_property PARENT ${pblock} [get_pblocks ${pblock}_primary]
      resize_pblock [get_pblocks ${pblock}_primary] -add {${rangeText region.ranges}}
      set_property SNAPPING_MODE ON [get_pblocks ${pblock}_primary]
      set_property IS_SOFT FALSE [get_pblocks ${pblock}_primary]
      add_cells_to_pblock [get_pblocks ${pblock}_primary] [get_cells -hierarchical -filter {NAME =~ ${cell}/* && IS_PRIMITIVE == 1 && PRIMITIVE_GROUP != CLOCK && REF_NAME != GND && REF_NAME != VCC && LOC == ""}]
    '';
  topology = {
    configurations = 1;
    regions = builtins.length checked;
  };
  description = {
    schemaVersion = 1;
    inherit board topology;
    coordinateSystem = "xilinx-site-and-clock-region-rectangles";
    staticFloorplanStrategy = checkedStaticFloorplanStrategy;
    regions = map (region: {
      region = region.index;
      ranges = map (range: range.value) region.ranges;
      clockRanges = map (range: range.value) region.clocks;
      clockRegionRanges = map (range: range.value) region.clockRegionRanges;
      inherit (region) nocHighIds;
    }) checked;
  };
  floorplan = pkgs.writeText "${name}.xdc" (lib.concatMapStringsSep "\n" render checked);
  manifest = pkgs.writeText "${name}.json" (builtins.toJSON description);
in
builtins.deepSeq checked {
  inherit
    topology
    floorplan
    manifest
    description
    ;
  cmakeFlags = [
    "-DN_REGIONS:STRING=${toString topology.regions}"
    "-DFPLAN_PATH:FILEPATH=${floorplan}"
    "-DVALIDATE_REGION_LAYOUT:BOOL=ON"
  ]
  ++ lib.optionals (checkedStaticFloorplanStrategy != "default") [
    "-DV80_STATIC_FLOORPLAN_STRATEGY:STRING=${checkedStaticFloorplanStrategy}"
  ];
}
