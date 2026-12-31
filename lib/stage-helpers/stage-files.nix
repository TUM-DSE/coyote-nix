# Passing checkpoints and reports from one stage to the next.
scope:
let
  inherit (scope)
    lib
    ;
in
{
  # Copy files of an earlier stage into the build directory. Checkpoints get
  # a common timestamp so make treats them as up to date.
  importStageFiles =
    {
      previousStage,
      paths,
      destination ? "$build_dir",
    }:
    ''
      ${lib.concatMapStringsSep "\n" (path: ''
        install -D -m0644 ${previousStage}/${path} ${destination}/${path}
      '') paths}
      if [ -d ${destination}/checkpoints ]; then
        chmod -R u+w ${destination}/checkpoints
        touch ${destination}/.imported-stage-timestamp
        find ${destination}/checkpoints -type f \
          -exec touch -r ${destination}/.imported-stage-timestamp {} +
      fi
    '';

  copyPreviousStageSetup =
    previousStage:
    {
      checkpointDirs ? [ ],
      reportDirs ? [ ],
      logDirs ? [ ],
      extraDirs ? [ ],
    }:
    let
      mkdirs = [
        "$build_dir/checkpoints"
        "$build_dir/reports"
        "$build_dir/logs"
      ]
      ++ map (dir: "$build_dir/checkpoints/${dir}") checkpointDirs
      ++ map (dir: "$build_dir/reports/${dir}") reportDirs
      ++ map (dir: "$build_dir/logs/${dir}") logDirs
      ++ extraDirs;
    in
    ''
      mkdir -p \
        ${lib.concatStringsSep " \\\n        " mkdirs}
      if [ -d ${previousStage}/checkpoints ]; then
        cp -a ${previousStage}/checkpoints/. "$build_dir/checkpoints/"
        touch "$build_dir/.imported-stage-timestamp"
        find "$build_dir/checkpoints" -type f \
          -exec touch -r "$build_dir/.imported-stage-timestamp" {} +
      fi
      if [ -d ${previousStage}/reports ]; then
        cp -a ${previousStage}/reports/. "$build_dir/reports/"
      fi
      if [ -d ${previousStage}/logs ]; then
        cp -a ${previousStage}/logs/. "$build_dir/logs/"
      fi
      chmod -R u+w "$build_dir/checkpoints" "$build_dir/reports" "$build_dir/logs"
    '';

  installCheckpointReports =
    {
      checkpointDirs ? [ ],
      reportDirs ? [ ],
      copyAllCheckpoints ? false,
      copyAllReports ? false,
    }:
    ''
      mkdir -p "$out/checkpoints" "$out/reports"
      ${lib.optionalString copyAllCheckpoints ''
        cp -r "$build_dir/checkpoints/." "$out/checkpoints/"
      ''}
      ${lib.optionalString (!copyAllCheckpoints) (
        lib.concatMapStringsSep "\n" (dir: ''
          cp -r "$build_dir/checkpoints/${dir}" "$out/checkpoints/"
        '') checkpointDirs
      )}
      ${lib.optionalString copyAllReports ''
        if [ -d "$build_dir/reports" ]; then
          cp -r "$build_dir/reports/." "$out/reports/"
        fi
      ''}
      ${lib.optionalString (!copyAllReports) (
        lib.concatMapStringsSep "\n" (dir: ''
          if [ -d "$build_dir/reports/${dir}" ]; then
            cp -r "$build_dir/reports/${dir}" "$out/reports/"
          fi
        '') reportDirs
      )}
    '';
}
