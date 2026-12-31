# Partial region rebuilds

A V80 shell can have several app regions. By default an app places and routes every region again, also the regions whose module did not change. Routing an unchanged region again can collide with static routes the shell took next to it. So an app that changes one region of a busy shell may fail to route.

`rebuildRegions = [ 2 ]` implements only region 2. Coyote (`APP_REBUILD_REGIONS`) then starts from the shell's routed configuration 0 (`checkpoints/config_0/shell_routed_c0.dcp`). It black-boxes the listed regions and locks the static design and every other region at routing level. Then it implements only the new modules. All regions are still synthesized.

The app contains partials only for the listed regions. `coyoteTwoStage.expectedBitstreams` lists them, and `coyoteTwoStage.regions` records the implemented and retained regions. To deploy, load the shell's own partials for the retained regions. `writeFullImage = true` also writes a full device image of this configuration.

The link stage and the final package check Coyote's evidence (`reports/config_0/app_retained_regions_link_c0.json` and `reports/config_0/app_retained_regions_c0.json`). Every retained region must have the placement and routing fingerprint of the shell's routed configuration 0, from that exact checkpoint. A difference always fails the build, whatever `strict` or `REQUIRE_PR_VERIFY` say.
