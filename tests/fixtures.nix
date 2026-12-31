# Evaluation fixtures of the checks: tools, packages and stage scripts built
# from fake inputs, and arguments the library must reject.
q:
let
  inherit (q)
    coyote
    coyoteDeltaBase
    coyoteDeltaCandidate
    coyoteNixLib
    pkgs
    site
    system
    ;

  evalTools = coyoteNixLib.mkTools {
    inherit pkgs;
    coyoteRoot = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
  };

  defaultCoyoteSourceChecks = coyoteNixLib.mkCoyoteSourceChecks {
    inherit pkgs;
    coyoteRoot = coyote;
  };

  coyoteDeltaPatch = ../tests/fixtures/coyote-d0e293-a2ea6a76.patch;

  coyoteDeltaArguments = {
    inherit pkgs;
    baseSource = coyoteDeltaBase;
    candidateSource = coyoteDeltaCandidate;
    patch = coyoteDeltaPatch;
    baseSourceId = "06d94332001897aa79cf950e18f6fa98315c38d3c10fe41678f1f5e68fc902b0";
    candidateSourceId = "876c2cfc1b8914a1791143eb5a307658eed59a46a44bcb340a98d42e47034706";
    patchSha256 = "0d0b4e254b6de98df76eda04543f7c10374957dda9d7812e087dae81e879b43e";
    changedPaths = [
      "scripts/cr_prjcts/cr_user.tcl.in"
      "tests/user_project_source_management/template_contract.tcl"
    ];
    policy = "user-project-generation";
  };

  verifiedCoyoteUserProjectDelta = coyoteNixLib.mkCoyoteSourceDelta coyoteDeltaArguments;

  invalidCoyoteDeltaRevisionEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteSourceDelta (
      coyoteDeltaArguments
      // {
        baseRevision = coyoteDeltaCandidate.rev;
      }
    )).drvPath
  );

  runtimeToolTestCoyoteRoot = pkgs.runCommand "coyote-runtime-tool-test-source" { } ''
    mkdir -p "$out/sw/include/coyote" "$out/sw/src"
    cat > "$out/sw/include/coyote/cRcnfg.hpp" <<'EOF'
    #pragma once
    #include <string>
    namespace coyote {
    class cRcnfg {
    public:
      explicit cRcnfg(unsigned int device = 0);
      void reconfigureApp(std::string bitstream_path, int vfid);
    };
    }
    EOF
    cat > "$out/sw/src/cRcnfg.cpp" <<'EOF'
    #include <coyote/cRcnfg.hpp>
    namespace coyote {
    cRcnfg::cRcnfg(unsigned int) { }
    void cRcnfg::reconfigureApp(std::string, int) { }
    }
    EOF
  '';

  runtimeTestTools = coyoteNixLib.mkTools {
    inherit pkgs;
    coyoteRoot = runtimeToolTestCoyoteRoot;
    xilinxShareRoot = "/nonexistent/xilinx";
  };

  embeddedToolFixture = pkgs.runCommand "xilinx-embedded-tool-fixture" { } ''
              root="$out/2025.1/Vitis"
              mkdir -p "$root/bin" "$root/gnu/armr5/lin/gcc-arm-none-eabi/bin"
              : > "$root/.settings64-Vitis.sh"
              for tool in xsdb bootgen armr5-none-eabi-gcc armr5-none-eabi-readelf; do
                case "$tool" in
                  armr5-*) dir="$root/gnu/armr5/lin/gcc-arm-none-eabi/bin" ;;
                  *) dir="$root/bin" ;;
                esac
                cat > "$dir/$tool" <<EOF
    #!${pkgs.bash}/bin/bash
    printf '%s %s\\n' "\$(basename "\$0")" "\$*"
    EOF
                chmod +x "$dir/$tool"
              done
  '';

  embeddedTestTools = coyoteNixLib.mkTools {
    inherit pkgs;
    coyoteRoot = runtimeToolTestCoyoteRoot;
    xilinxShareRoot = embeddedToolFixture;
  };

  fakeXilinxShell = pkgs.writeShellScript "fake-xilinx-shell" ''
    test "$1" = -c
    command="$2"
    shift 2
    test "$1" = --
    shift
    exec ${pkgs.bash}/bin/bash -c "$command" -- "$@"
  '';

  fakeBootgen = pkgs.writeShellApplication {
    name = "bootgen";
    text = ''
      test "''${COYOTE_NIX_XILINX_VERSION:-}" = 2025.1
      test "$#" -eq 7
      test "$1" = -arch && test "$2" = versal
      test "$3" = -image && test "$4" = deployment.bif
      test "$5" = -w && test "$6" = -o
      test -f "$4" && test -f platform-base.pdi && test -f firmware.elf
      grep -F 'type=bootimage, file=platform-base.pdi' "$4" >/dev/null
      grep -F 'core=r5-0, file=firmware.elf' "$4" >/dev/null
      printf 'fake bootgen output\n' > "$7"
      sha256sum platform-base.pdi firmware.elf "$4" >> "$7"
    '';
  };

  fakeR5ElfCheck = pkgs.writeShellApplication {
    name = "coyote-r5-elf-check";
    text = ''
      test "$1" = --elf && test -f "$2"
      test "$3" = --contract && test -f "$4"
    '';
  };

  fakeR5Tools = evalTools // {
    bootgen = fakeBootgen;
    r5-elf-check = fakeR5ElfCheck;
  };

  fakePlatformContractId = "platform-contract-fixture";

  fakePlatformContract = pkgs.writeText "platform-contract-fixture.json" (
    builtins.toJSON {
      api = "fixture";
      platformContractId = fakePlatformContractId;
    }
  );

  fakePlatform =
    (pkgs.runCommand "r5-platform-fixture" { nativeBuildInputs = [ pkgs.jq ]; } ''
      mkdir -p "$out/bitstreams" "$out/metadata"
      printf 'base PDI fixture\n' > "$out/bitstreams/cyt_top_base.pdi"
      cp ${fakePlatformContract} "$out/metadata/platform-contract.json"
      base_sha="$(sha256sum "$out/bitstreams/cyt_top_base.pdi" | cut -d' ' -f1)"
      jq -n --arg api 'coyote-nix.v80-r5-platform/v1' \
        --arg platformId 'platform-fixture' \
        --arg platformContractId ${pkgs.lib.escapeShellArg fakePlatformContractId} \
        --arg xilinxVersion '2025.1' --arg subsystemId '0x1c000000' \
        --arg basePdiPath 'bitstreams/cyt_top_base.pdi' --arg baseSha256 "$base_sha" \
        '{api:$api,platformId:$platformId,platformContractId:$platformContractId,
          xilinxVersion:$xilinxVersion,subsystemId:$subsystemId,
          basePdi:{path:$basePdiPath,sha256:$baseSha256}}' > "$out/metadata/platform.json"
    '')
    // {
      coyoteR5Platform = {
        api = "coyote-nix.v80-r5-platform/v1";
        platformId = "platform-fixture";
        platformContractId = fakePlatformContractId;
        subsystemId = "0x1c000000";
        xilinxVersion = "2025.1";
        basePdi = "bitstreams/cyt_top_base.pdi";
        metadata = "metadata/platform.json";
        contract = "metadata/platform-contract.json";
      };
    };

  fakeFirmware =
    (pkgs.runCommand "r5-firmware-fixture" { nativeBuildInputs = [ pkgs.jq ]; } ''
      mkdir -p "$out/firmware" "$out/metadata"
      printf 'ELF fixture\n' > "$out/firmware/r5.elf"
      cp ${fakePlatformContract} "$out/metadata/platform-contract.json"
      elf_sha="$(sha256sum "$out/firmware/r5.elf" | cut -d' ' -f1)"
      firmware_id="$(printf '%s\\0%s\\0%s\\n' 'coyote-nix-r5-firmware-v1' \
        'scratch-probe' "$elf_sha" | sha256sum | cut -d' ' -f1)"
      printf '%s\n' "$firmware_id" > "$out/metadata/firmware-id"
      jq -n --arg api 'coyote-nix.r5-firmware/v1' --arg firmwareAbi 'scratch-probe' \
        --arg firmwareId "$firmware_id" \
        --arg platformContractId ${pkgs.lib.escapeShellArg fakePlatformContractId} \
        --arg elfPath 'firmware/r5.elf' --arg elfSha256 "$elf_sha" \
        '{api:$api,firmwareAbi:$firmwareAbi,firmwareId:$firmwareId,
          platformContractId:$platformContractId,elf:{path:$elfPath,sha256:$elfSha256}}' \
        > "$out/metadata/firmware.json"
    '')
    // {
      coyoteR5Firmware = {
        api = "coyote-nix.r5-firmware/v1";
        firmwareAbi = "scratch-probe";
        platformContractId = fakePlatformContractId;
        elf = "firmware/r5.elf";
        metadata = "metadata/firmware.json";
      };
    };

  fakeR5Deployment = coyoteNixLib.mkCoyoteR5BootPackage {
    inherit pkgs;
    tools = fakeR5Tools;
    pname = "r5-deployment-fixture";
    platformPackage = fakePlatform;
    firmwarePackage = fakeFirmware;
  };

  mismatchedFirmware = fakeFirmware // {
    coyoteR5Firmware = fakeFirmware.coyoteR5Firmware // {
      platformContractId = "wrong-platform-contract";
    };
  };

  mismatchedBootEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteR5BootPackage {
      inherit pkgs;
      tools = fakeR5Tools;
      pname = "r5-deployment-mismatch";
      platformPackage = fakePlatform;
      firmwarePackage = mismatchedFirmware;
    }).coyoteR5Deployment.api
  );

  evalStageHelpers = import ../lib/coyoteHwStageHelpers.nix {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
  };

  artifactManifestSnippet = evalStageHelpers.writeArtifactManifest {
    roots = [
      "$out/checkpoints"
      "$out/bitstreams"
    ];
    output = "$out/artifacts.json";
  };

  bitgenCompletionSnippet = evalStageHelpers.finalBitgenCommand [ "cyt_top.bit" ];

  evalBoardPackages = coyoteNixLib.mkCoyoteBoardPackages {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pnamePrefix = "example";
    projectName = "example-project";
    boards = {
      u280 = {
        xilinxVersion = "site-selected-u280-build-version";
        simXilinxVersion = "site-selected-u280-sim-version";
        finalEnablePr = false;
      };
      v80 = {
        xilinxVersion = "site-selected-v80-build-version";
        staticBuild = true;
        routedCmakeFlags = [ "-DIMPLEMENTATION_ROUTE_DIRECTIVE:STRING=AggressiveExplore" ];
      };
    };
  };

  evalReusedV80Synthesis = coyoteNixLib.mkCoyoteBoardPackages {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pnamePrefix = "example-v80-candidate";
    projectName = "example-project";
    boards.v80 = {
      xilinxVersion = "site-selected-v80-build-version";
      staticBuild = true;
      synthesisPackage = evalBoardPackages."example-v80-synth";
    };
  };

  evalImportedU280Static = coyoteNixLib.mkCoyoteBoardPackages {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pnamePrefix = "example-imported";
    projectName = "example-project";
    boards.u280 = {
      xilinxVersion = "2023.2";
      staticCheckpoint = {
        stage = ../.;
        checkpointSha256 = builtins.concatStringsSep "" (builtins.genList (_: "2") 64);
        coyoteSourceId = builtins.hashString "sha256" (toString ../.);
        fixedRouteNets = 7;
      };
    };
  };

  invalidLegacyU280StaticEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteBoardPackages {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pnamePrefix = "invalid-legacy";
      boards.u280 = {
        xilinxVersion = "2023.2";
        staticCheckpointDirectory = "/nonexistent/unchecked-static";
      };
    })."invalid-legacy-u280-static".drvPath
  );

  evalU280Shell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-u280-shell";
    board = "u280";
    xilinxVersion = "2023.2";
    synthesisAnalysis = {
      enable = true;
      enforce = true;
    };
    timingOracle.enforce = true;
    implementation.enforceTiming = true;
  };

  evalV80Shell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    staticPath = "/nonexistent/external-static-marker";
    synthesisAnalysis = {
      enable = true;
      enforce = true;
      rejectSetupWnsBelow = -0.25;
      passSetupWnsAtLeast = 0.75;
      maximumLogicLevels = 12;
      maxPaths = 64;
      maxFanoutNets = 32;
    };
    timingOracle = {
      enforce = true;
      rejectRqaBelow = 2;
      passRqaAtLeast = 5;
      maxPaths = 64;
    };
  };

  evalV80MultiRegionShell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-multi-region-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    implementation.topology = {
      configurations = 1;
      regions = 3;
    };
  };

  evalV80MultiRegionApuShell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-multi-region-apu-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    cmakeFlags = [ "-DEN_APU:STRING=1" ];
    implementation.topology = {
      configurations = 1;
      regions = 3;
    };
  };

  evalV80MultiRegionDefaultClockShell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-multi-region-default-clock-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    cmakeFlags = [ "-DSCLK_F:STRING=250" ];
    implementation.topology = {
      configurations = 1;
      regions = 3;
    };
  };

  evalV80MultiRegionCustomClockShell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-multi-region-custom-clock-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    cmakeFlags = [ "-DSCLK_F:STRING=375" ];
    implementation.topology = {
      configurations = 1;
      regions = 3;
    };
  };

  evalV80MultiRegionApp = coyoteNixLib.mkCoyoteAppPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-multi-region-app";
    shellPackage = evalV80MultiRegionShell;
  };

  # Implements region 2 only; regions 0 and 1 stay as in the shell.
  evalV80RebuildRegionApp = coyoteNixLib.mkCoyoteAppPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-rebuild-region-app";
    shellPackage = evalV80MultiRegionShell;
    rebuildRegions = [ 2 ];
    writeFullImage = true;
  };

  invalidV80RebuildRegionEvals =
    map
      (
        args:
        let
          contract =
            (coyoteNixLib.mkCoyoteAppPackage (
              {
                inherit pkgs;
                tools = evalTools;
                coyoteRoot = ../.;
                hwSource = ../.;
                xilinxShareRoot = "/nonexistent/xilinx";
                pname = "invalid-v80-rebuild-region-app";
                shellPackage = evalV80MultiRegionShell;
              }
              // args
            )).coyoteTwoStage;
          observed = [
            contract.expectedBitstreams
            contract.appCmakeFlags
          ];
        in
        builtins.tryEval (builtins.deepSeq observed observed)
      )
      [
        { rebuildRegions = [ ]; }
        { rebuildRegions = [ 3 ]; }
        {
          rebuildRegions = [
            1
            1
          ];
        }
        { cmakeFlags = [ "-DAPP_REBUILD_REGIONS:STRING=2" ]; }
      ];

  evalV80MultiRegionExternalStaticShell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-multi-region-external-static-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    staticPath = "/site/static/v80-gen5";
    cmakeFlags = [ "-DPCIE_GEN:STRING=5" ];
    implementation.topology = {
      configurations = 1;
      regions = 3;
    };
  };

  evalV80MaxRegionShell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-max-region-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    implementation.topology = {
      configurations = 1;
      regions = 15;
    };
  };

  invalidV80TopologyEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteShellPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-v80-topology-shell";
      board = "v80";
      xilinxVersion = "site-selected-v80-build-version";
      implementation.topology = {
        configurations = 2;
        regions = 3;
      };
    }).coyoteTwoStage.topology
  );

  invalidV80RegionLimitEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteShellPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-v80-region-limit-shell";
      board = "v80";
      xilinxVersion = "site-selected-v80-build-version";
      implementation.topology = {
        configurations = 1;
        regions = 16;
      };
    }).coyoteTwoStage.physical.units.config_0.link.drvPath
  );

  invalidU280MultiRegionEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteShellPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-u280-multi-region-shell";
      board = "u280";
      xilinxVersion = "2023.2";
      implementation.topology = {
        configurations = 1;
        regions = 2;
      };
    }).coyoteTwoStage.topology
  );

  invalidV80ShellRegionFlagEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteShellPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-v80-region-flag-shell";
      board = "v80";
      xilinxVersion = "site-selected-v80-build-version";
      cmakeFlags = [ "-DN_REGIONS:STRING=2" ];
      implementation.topology = {
        configurations = 1;
        regions = 3;
      };
    }).coyoteTwoStage.physical.units.config_0.link.drvPath
  );

  invalidV80AppRegionFlagEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-v80-app-region-flag";
      shellPackage = evalV80MultiRegionShell;
      cmakeFlags = [ "-DN_REGIONS:STRING=2" ];
    }).coyoteTwoStage.physical.stages.link.drvPath
  );

  invalidV80AppTopologyEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-v80-multi-region-app";
      shellPackage = evalV80MultiRegionShell;
      implementation.topology = {
        configurations = 1;
        regions = 2;
      };
    }).coyoteTwoStage.topology
  );

  evalV80ShellRetuned = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    staticPath = "/nonexistent/external-static-marker";
    synthesisAnalysis = {
      enable = true;
      enforce = true;
      rejectSetupWnsBelow = -0.5;
      passSetupWnsAtLeast = 1.0;
      maximumLogicLevels = 12;
      maxPaths = 64;
      maxFanoutNets = 32;
    };
    timingOracle = {
      enforce = true;
      rejectRqaBelow = 2;
      passRqaAtLeast = 5;
      maxPaths = 64;
    };
  };

  evalV80ShellRouteRetuned = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
    staticPath = "/nonexistent/external-static-marker";
    synthesisAnalysis = {
      enable = true;
      enforce = true;
      rejectSetupWnsBelow = -0.25;
      passSetupWnsAtLeast = 0.75;
      maximumLogicLevels = 12;
      maxPaths = 64;
      maxFanoutNets = 32;
    };
    timingOracle = {
      enforce = true;
      rejectRqaBelow = 2;
      passRqaAtLeast = 5;
      maxPaths = 64;
    };
    implementation.directives.route = "NoTimingRelaxation";
  };

  invalidSynthesisAnalysisEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteShellPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-synthesis-v80-shell";
      board = "v80";
      xilinxVersion = "site-selected-v80-build-version";
      synthesisAnalysis = {
        enable = true;
        rejectSetupWnsBelow = 1.0;
        passSetupWnsAtLeast = 0.5;
      };
    }).coyoteTwoStage.synthesisAnalysis.policy
  );

  invalidTimingOracleEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteShellPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-v80-shell";
      board = "v80";
      xilinxVersion = "site-selected-v80-build-version";
      timingOracle = {
        rejectRqaBelow = 4;
        passRqaAtLeast = 3;
      };
    }).coyoteTwoStage.timingOracle.policy
  );

  fakeV80StaticBuild = pkgs.runCommand "fake-v80-static-build" { } ''
    mkdir -p "$out/checkpoints/static" "$out/reports"
    printf 'synthesized static\n' > "$out/checkpoints/static/static_synthed.dcp"
    printf 'routed locked static\n' > "$out/checkpoints/static_routed_locked.dcp"
    printf 'retained report\n' > "$out/reports/static.rpt"
  '';

  evalV80StaticCheckpoints = coyoteNixLib.mkCoyoteV80StaticCheckpointPackage {
    inherit pkgs;
    staticPackage = fakeV80StaticBuild;
    pcieGeneration = 5;
    pname = "example-v80-static-checkpoints";
  };

  invalidV80StaticGenerationEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteV80StaticCheckpointPackage {
      inherit pkgs;
      staticPackage = fakeV80StaticBuild;
      pcieGeneration = 3;
    }).coyoteV80StaticCheckpoints.pcieGeneration
  );

  evalU280App = coyoteNixLib.mkCoyoteAppPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-u280-app";
    shellPackage = evalU280Shell;
  };

  mkEvalV80App =
    enableElaboration:
    coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs enableElaboration;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "example-v80-app";
      shellPackage = evalV80Shell;
    };

  evalV80App = mkEvalV80App false;

  evalV80ElaboratedApp = mkEvalV80App true;

  evalDeltaU280Shell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = coyoteDeltaBase;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-delta-u280-shell";
    board = "u280";
    xilinxVersion = "2023.2";
  };

  evalDeltaU280App = coyoteNixLib.mkCoyoteAppPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = coyoteDeltaBase;
    userProjectCoyoteSource = verifiedCoyoteUserProjectDelta;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-delta-u280-app";
    shellPackage = evalDeltaU280Shell;
  };

  evalDeltaV80Shell = coyoteNixLib.mkCoyoteShellPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = coyoteDeltaBase;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-delta-v80-shell";
    board = "v80";
    xilinxVersion = "site-selected-v80-build-version";
  };

  invalidDeltaV80AppEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = coyoteDeltaBase;
      userProjectCoyoteSource = verifiedCoyoteUserProjectDelta;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-delta-v80-app";
      shellPackage = evalDeltaV80Shell;
    }).drvPath
  );

  invalidMismatchedCoyoteAppEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = coyoteDeltaCandidate;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-mismatched-coyote-app";
      shellPackage = evalDeltaU280Shell;
    }).drvPath
  );

  unverifiedCoyoteSource = pkgs.runCommand "unverified-coyote-source" { } ''
    mkdir -p "$out"
  '';

  invalidUnverifiedDeltaAppEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = coyoteDeltaBase;
      userProjectCoyoteSource = unverifiedCoyoteSource;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-unverified-delta-app";
      shellPackage = evalDeltaU280Shell;
    }).drvPath
  );

  evalDeltaImportedU280Static = coyoteNixLib.mkCoyoteBoardPackages {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = coyoteDeltaBase;
    userProjectCoyoteSource = verifiedCoyoteUserProjectDelta;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pnamePrefix = "example-delta-imported";
    projectName = "example-project";
    boards.u280 = {
      xilinxVersion = "2023.2";
      staticCheckpoint = {
        stage = ../.;
        checkpointSha256 = builtins.concatStringsSep "" (builtins.genList (_: "2") 64);
        coyoteSourceId = coyoteDeltaArguments.baseSourceId;
        fixedRouteNets = 7;
      };
    };
  };

  invalidDeltaWithoutImportedStaticEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteBoardPackages {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = coyoteDeltaBase;
      userProjectCoyoteSource = verifiedCoyoteUserProjectDelta;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pnamePrefix = "invalid-delta-no-import";
      boards.u280.xilinxVersion = "2023.2";
    })."invalid-delta-no-import-u280".drvPath
  );

  invalidDeltaMismatchedBaseEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteBoardPackages {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      userProjectCoyoteSource = verifiedCoyoteUserProjectDelta;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pnamePrefix = "invalid-delta-base";
      boards.u280 = {
        xilinxVersion = "2023.2";
        staticCheckpoint = {
          stage = ../.;
          checkpointSha256 = builtins.concatStringsSep "" (builtins.genList (_: "2") 64);
          coyoteSourceId = builtins.hashString "sha256" (toString ../.);
          fixedRouteNets = 7;
        };
      };
    })."invalid-delta-base-u280".drvPath
  );

  evalV80AppPortfolio = coyoteNixLib.mkCoyoteAppPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-portfolio-app";
    shellPackage = evalV80Shell;
    implementation.placementPortfolio = {
      candidates = [
        {
          id = "balanced";
          placeDirective = "Default";
          physOptDirective = "Explore";
          resources = {
            cores = 8;
            ramMiB = 65536;
            scratchMiB = 131072;
            licenses = [ "vivado-implementation" ];
          };
        }
        {
          id = "spread";
          placeDirective = "SSI_SpreadLogic_high";
          physOptDirective = "AggressiveExplore";
          resources = {
            cores = 6;
            ramMiB = 65536;
            scratchMiB = 131072;
            licenses = [ "vivado-implementation" ];
          };
        }
      ];
      routeCandidates = [ "balanced" ];
      recommendationPolicy = {
        schemaVersion = 1;
        api = "coyote-nix.placement-recommendation-policy/v1";
        maxRouteCandidates = 2;
        weights = {
          rqa = 1000000;
          setupSlackPerPs = 1;
          logicLevelPenalty = 100;
          congestionPenalty = 1000;
        };
      };
    };
  };

  invalidUnboundedPortfolioEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-v80-portfolio-app";
      shellPackage = evalV80Shell;
      implementation.placementPortfolio = {
        candidates =
          map
            (id: {
              inherit id;
              placeDirective = "Default";
              physOptDirective = "Explore";
              resources = {
                cores = 8;
                ramMiB = 65536;
                scratchMiB = 131072;
                licenses = [ "vivado-implementation" ];
              };
            })
            [
              "one"
              "two"
              "three"
              "four"
            ];
        routeCandidates = [ ];
        recommendationPolicy = { };
      };
    }).coyoteTwoStage.physical.placementPortfolio
  );

  invalidRouteSelectionEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "invalid-v80-route-selection";
      shellPackage = evalV80Shell;
      implementation.placementPortfolio = {
        candidates =
          map
            (id: {
              inherit id;
              placeDirective = "Default";
              physOptDirective = "Explore";
              resources = {
                cores = 8;
                ramMiB = 65536;
                scratchMiB = 131072;
                licenses = [ "vivado-implementation" ];
              };
            })
            [
              "one"
              "two"
              "three"
            ];
        routeCandidates = [
          "one"
          "two"
          "three"
        ];
        recommendationPolicy = { };
      };
    }).coyoteTwoStage.physical.placementPortfolio
  );

  evalV80AppRetuned = coyoteNixLib.mkCoyoteAppPackage {
    inherit pkgs;
    tools = evalTools;
    coyoteRoot = ../.;
    hwSource = ../.;
    xilinxShareRoot = "/nonexistent/xilinx";
    pname = "example-v80-app";
    shellPackage = evalV80Shell;
    implementation.directives.route = "NoTimingRelaxation";
  };

  mismatchedAppBoardEval = builtins.tryEval (
    (coyoteNixLib.mkCoyoteAppPackage {
      inherit pkgs;
      tools = evalTools;
      coyoteRoot = ../.;
      hwSource = ../.;
      xilinxShareRoot = "/nonexistent/xilinx";
      pname = "example-mismatched-app";
      shellPackage = evalU280Shell;
      board = "v80";
    }).coyoteTwoStage.board
  );

  twoStageContractFixture = pkgs.writeText "two-stage-contract.json" (
    builtins.toJSON {
      u280 = {
        shellStages = evalU280Shell.coyoteTwoStage.stageNames;
        shellPblock = evalU280Shell.coyoteTwoStage.enShellPblock;
        shellBitstreams = evalU280Shell.coyoteTwoStage.expectedBitstreams;
        appBitstreams = evalU280App.coyoteTwoStage.expectedBitstreams;
      };
      v80 = {
        shellStages = evalV80Shell.coyoteTwoStage.stageNames;
        shellPblock = evalV80Shell.coyoteTwoStage.enShellPblock;
        shellBitstreams = evalV80Shell.coyoteTwoStage.expectedBitstreams;
        appBitstreams = evalV80App.coyoteTwoStage.expectedBitstreams;
      };
    }
  );

  phaseScript = name: text: pkgs.writeText name (builtins.unsafeDiscardStringContext text);

  twoStagePhaseScripts = [
    (phaseScript "u280-shell-build-phase.sh" evalU280Shell.buildPhase)
    (phaseScript "u280-shell-install-phase.sh" evalU280Shell.installPhase)
    (phaseScript "u280-shell-synthesis-analysis-raw-build-phase.sh" evalU280Shell.coyoteTwoStage.stages.synthesisAnalysisRaw.buildPhase)
    (phaseScript "u280-shell-synthesis-analysis-raw-install-phase.sh" evalU280Shell.coyoteTwoStage.stages.synthesisAnalysisRaw.installPhase)
    (phaseScript "u280-shell-timing-oracle-build-phase.sh" evalU280Shell.coyoteTwoStage.stages.timingOracle.buildPhase)
    (phaseScript "u280-shell-timing-oracle-install-phase.sh" evalU280Shell.coyoteTwoStage.stages.timingOracle.installPhase)
    (phaseScript "u280-shell-physical-link-build-phase.sh" evalU280Shell.coyoteTwoStage.physical.units.shell.link.buildPhase)
    (phaseScript "u280-shell-physical-route-build-phase.sh" evalU280Shell.coyoteTwoStage.physical.units.shell.route.buildPhase)
    (phaseScript "u280-shell-config-route-build-phase.sh" evalU280Shell.coyoteTwoStage.physical.units.config_0.route.buildPhase)
    (phaseScript "u280-shell-config-validate-build-phase.sh" evalU280Shell.coyoteTwoStage.physical.units.config_0.validate.buildPhase)
    (phaseScript "u280-shell-config-finalize-build-phase.sh" evalU280Shell.coyoteTwoStage.physical.units.config_0.finalize.buildPhase)
    (phaseScript "u280-app-elaboration-build-phase.sh" evalU280App.coyoteTwoStage.stages.elaboration.buildPhase)
    (phaseScript "u280-app-elaboration-install-phase.sh" evalU280App.coyoteTwoStage.stages.elaboration.installPhase)
    (phaseScript "u280-app-synth-build-phase.sh" evalU280App.coyoteTwoStage.stages.synth.buildPhase)
    (phaseScript "u280-app-link-build-phase.sh" evalU280App.coyoteTwoStage.stages.link.buildPhase)
    (phaseScript "u280-app-link-install-phase.sh" evalU280App.coyoteTwoStage.stages.link.installPhase)
    (phaseScript "u280-app-route-build-phase.sh" evalU280App.coyoteTwoStage.stages.route.buildPhase)
    (phaseScript "u280-app-build-phase.sh" evalU280App.buildPhase)
    (phaseScript "u280-app-install-phase.sh" evalU280App.installPhase)
    (phaseScript "delta-u280-app-link-build-phase.sh" evalDeltaU280App.coyoteTwoStage.stages.link.buildPhase)
    (phaseScript "delta-u280-app-link-install-phase.sh" evalDeltaU280App.coyoteTwoStage.stages.link.installPhase)
    (phaseScript "delta-u280-app-route-build-phase.sh" evalDeltaU280App.coyoteTwoStage.stages.route.buildPhase)
    (phaseScript "delta-u280-app-route-install-phase.sh" evalDeltaU280App.coyoteTwoStage.stages.route.installPhase)
    (phaseScript "delta-u280-app-final-build-phase.sh" evalDeltaU280App.buildPhase)
    (phaseScript "v80-shell-build-phase.sh" evalV80Shell.buildPhase)
    (phaseScript "v80-shell-install-phase.sh" evalV80Shell.installPhase)
    (phaseScript "v80-shell-synthesis-analysis-raw-build-phase.sh" evalV80Shell.coyoteTwoStage.stages.synthesisAnalysisRaw.buildPhase)
    (phaseScript "v80-shell-synthesis-analysis-raw-install-phase.sh" evalV80Shell.coyoteTwoStage.stages.synthesisAnalysisRaw.installPhase)
    (phaseScript "v80-shell-timing-oracle-build-phase.sh" evalV80Shell.coyoteTwoStage.stages.timingOracle.buildPhase)
    (phaseScript "v80-shell-timing-oracle-install-phase.sh" evalV80Shell.coyoteTwoStage.stages.timingOracle.installPhase)
    (phaseScript "v80-shell-link-build-phase.sh" evalV80Shell.coyoteTwoStage.physical.units.config_0.link.buildPhase)
    (phaseScript "v80-shell-route-build-phase.sh" evalV80Shell.coyoteTwoStage.physical.units.config_0.route.buildPhase)
    (phaseScript "v80-shell-validate-build-phase.sh" evalV80Shell.coyoteTwoStage.physical.units.config_0.validate.buildPhase)
    (phaseScript "v80-shell-finalize-build-phase.sh" evalV80Shell.coyoteTwoStage.physical.units.config_0.finalize.buildPhase)
    (phaseScript "v80-app-link-build-phase.sh" evalV80App.coyoteTwoStage.stages.link.buildPhase)
    (phaseScript "v80-app-link-install-phase.sh" evalV80App.coyoteTwoStage.stages.link.installPhase)
    (phaseScript "v80-app-route-build-phase.sh" evalV80App.coyoteTwoStage.stages.route.buildPhase)
    (phaseScript "v80-app-build-phase.sh" evalV80App.buildPhase)
    (phaseScript "v80-app-install-phase.sh" evalV80App.installPhase)
    (phaseScript "v80-rebuild-region-app-link-install-phase.sh" evalV80RebuildRegionApp.coyoteTwoStage.stages.link.installPhase)
    (phaseScript "v80-rebuild-region-app-install-phase.sh" evalV80RebuildRegionApp.installPhase)
  ];

  # These checks evaluate packages whose supported host is x86_64 only.
  x86Check = name: if system == "x86_64-linux" then name else null;

  xilplmiVendorSources = import ../lib/xilplmiVendorSources.nix {
    inherit pkgs;
    inherit (site.lib) xilinxShareRoot;
  };

  xilplmiSparseIpiToolData = import ../lib/xilplmiSparseIpiToolData.nix {
    inherit pkgs;
    vendorSources = xilplmiVendorSources;
  };
in
{
  inherit
    evalTools
    defaultCoyoteSourceChecks
    coyoteDeltaPatch
    coyoteDeltaArguments
    verifiedCoyoteUserProjectDelta
    invalidCoyoteDeltaRevisionEval
    runtimeToolTestCoyoteRoot
    runtimeTestTools
    embeddedToolFixture
    embeddedTestTools
    fakeXilinxShell
    fakeBootgen
    fakeR5ElfCheck
    fakeR5Tools
    fakePlatformContractId
    fakePlatformContract
    fakePlatform
    fakeFirmware
    fakeR5Deployment
    mismatchedFirmware
    mismatchedBootEval
    evalStageHelpers
    artifactManifestSnippet
    bitgenCompletionSnippet
    evalBoardPackages
    evalReusedV80Synthesis
    evalImportedU280Static
    invalidLegacyU280StaticEval
    evalU280Shell
    evalV80Shell
    evalV80MultiRegionShell
    evalV80MultiRegionApuShell
    evalV80MultiRegionDefaultClockShell
    evalV80MultiRegionCustomClockShell
    evalV80MultiRegionApp
    evalV80RebuildRegionApp
    invalidV80RebuildRegionEvals
    evalV80MultiRegionExternalStaticShell
    evalV80MaxRegionShell
    invalidV80TopologyEval
    invalidV80RegionLimitEval
    invalidU280MultiRegionEval
    invalidV80ShellRegionFlagEval
    invalidV80AppRegionFlagEval
    invalidV80AppTopologyEval
    evalV80ShellRetuned
    evalV80ShellRouteRetuned
    invalidSynthesisAnalysisEval
    invalidTimingOracleEval
    fakeV80StaticBuild
    evalV80StaticCheckpoints
    invalidV80StaticGenerationEval
    evalU280App
    mkEvalV80App
    evalV80App
    evalV80ElaboratedApp
    evalDeltaU280Shell
    evalDeltaU280App
    evalDeltaV80Shell
    invalidDeltaV80AppEval
    invalidMismatchedCoyoteAppEval
    unverifiedCoyoteSource
    invalidUnverifiedDeltaAppEval
    evalDeltaImportedU280Static
    invalidDeltaWithoutImportedStaticEval
    invalidDeltaMismatchedBaseEval
    evalV80AppPortfolio
    invalidUnboundedPortfolioEval
    invalidRouteSelectionEval
    evalV80AppRetuned
    mismatchedAppBoardEval
    twoStageContractFixture
    phaseScript
    twoStagePhaseScripts
    x86Check
    xilplmiVendorSources
    xilplmiSparseIpiToolData
    ;
}
