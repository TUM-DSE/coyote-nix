# Verified source deltas

Normally a shell and its apps use one Coyote source. Sometimes an accepted U280 shell must stay as it is, but app builds need a later fix in Coyote's user-project generation. A verified source delta allows exactly that and nothing more.

## What is checked

`mkCoyoteSourceDelta` takes a base source, a candidate source and a patch. It checks, during evaluation and again in the build:

- the sources and the patch are store paths, with matching revisions and identities;
- `changedPaths`, sorted, equals both the files the patch touches and the full difference between the trees;
- the policy `user-project-generation` allows every changed path: user-project generation and its tests;
- no deletions, mode changes, symlinks or undeclared files, and the patch result equals the candidate.

The output rebuilds the candidate from the base and the patch and records manifests. Every stage that uses it checks the proof again before CMake runs.

## Where it applies

`userProjectCoyoteSource` is accepted by `mkCoyoteAppPackage` for U280 apps, and by `mkCoyoteBoardPackages` for a U280-only flow that imports a static checkpoint. Everything else fails during evaluation: the V80, several boards, flows without imported static, unverified or mismatched sources. The shell and the static import keep using `coyoteRoot`. Only app elaboration and the later app stages use the patched source.

## Physical checks

The link, place and route stages compare their checkpoint with the accepted shell's. Partition pins, fixed placement and fixed routing outside the app region must be identical. Each writes `reports/config_0/source-delta-<phase>/gate.json` (`reports/source-delta-<phase>/` in the board flow). Missing evidence, a changed identity or any drift stops the build before the image.
