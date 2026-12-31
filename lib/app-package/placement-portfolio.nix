# Optional V80 placement candidates, their diagnosis and the advisory
# recommendation.
scope:
let
  inherit (scope)
    boardProfile
    implementation
    lib
    mkAppValidationResult
    mkPhysicalStage
    mkPlacementDiagnosis
    mkPlacementRecommendation
    opt
    placeFlags
    pname
    routeFlags
    validateFlags
    ;
in
rec {
  placementPortfolio = implementation.placementPortfolio or null;
  candidateDefinitions =
    if placementPortfolio == null then [ ] else placementPortfolio.candidates or [ ];
  candidateIds = map (candidate: candidate.id or "") candidateDefinitions;
  uniqueCandidateIds = lib.unique candidateIds;
  validCandidateId =
    value: builtins.isString value && builtins.match "[a-z][a-z0-9-]{0,31}" value != null;
  validCandidateResources =
    resources:
    builtins.isAttrs resources
    &&
      builtins.attrNames resources == [
        "cores"
        "licenses"
        "ramMiB"
        "scratchMiB"
      ]
    && builtins.isInt resources.cores
    && resources.cores > 0
    && builtins.isInt resources.ramMiB
    && resources.ramMiB > 0
    && builtins.isInt resources.scratchMiB
    && resources.scratchMiB > 0
    && builtins.isList resources.licenses
    && resources.licenses != [ ]
    && builtins.all (license: builtins.isString license && license != "") resources.licenses;
  validCandidate =
    candidate:
    builtins.isAttrs candidate
    &&
      builtins.attrNames candidate == [
        "id"
        "physOptDirective"
        "placeDirective"
        "resources"
      ]
    && validCandidateId candidate.id
    && builtins.isString candidate.placeDirective
    && candidate.placeDirective != ""
    && builtins.isString candidate.physOptDirective
    && candidate.physOptDirective != ""
    && validCandidateResources candidate.resources;
  routeCandidateIds =
    if placementPortfolio == null then [ ] else placementPortfolio.routeCandidates or [ ];
  checkedPlacementPortfolio =
    if placementPortfolio == null then
      null
    else if boardProfile.board != "v80" then
      throw "coyote-nix: placement portfolios currently support only V80"
    else if
      !builtins.elem (builtins.length candidateDefinitions) [
        2
        3
      ]
    then
      throw "coyote-nix: a placement portfolio requires two or three candidates"
    else if
      builtins.length uniqueCandidateIds != builtins.length candidateIds
      || !builtins.all validCandidate candidateDefinitions
    then
      throw (
        lib.concatStrings [
          "coyote-nix: placement candidates require unique canonical IDs, directives,"
          " and explicit resources"
        ]
      )
    else if
      builtins.length routeCandidateIds > 2
      || builtins.length (lib.unique routeCandidateIds) != builtins.length routeCandidateIds
      || !builtins.all (candidateId: builtins.elem candidateId candidateIds) routeCandidateIds
    then
      throw "coyote-nix: routeCandidates must select at most two distinct declared candidates"
    else if !(placementPortfolio ? recommendationPolicy) then
      throw "coyote-nix: placementPortfolio.recommendationPolicy is required"
    else
      placementPortfolio;

  mkPortfolioCandidate =
    candidate:
    let
      candidatePlace = mkPhysicalStage {
        phase = "place";
        stageName = "place-${candidate.id}";
        predecessor = opt;
        inputPath = "checkpoints/config_0/shell_opted_c0.dcp";
        outputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
        inherit (candidate.resources) cores;
        extraFlags = placeFlags candidate.placeDirective candidate.physOptDirective;
      };
      candidateDiagnosis = mkPlacementDiagnosis {
        pname = "${pname}-diagnosis-${candidate.id}";
        stage = candidatePlace;
        reportDirectory = "reports/config_0";
        reportSuffix = "_c0";
        candidateId = candidate.id;
        strategy = {
          candidateId = candidate.id;
          place = candidate.placeDirective;
          physOpt = candidate.physOptDirective;
        };
      };
      selectedForRoute = builtins.elem candidate.id routeCandidateIds;
      candidateRoute =
        if !selectedForRoute then
          null
        else
          mkPhysicalStage {
            phase = "route";
            stageName = "route-${candidate.id}";
            predecessor = candidatePlace;
            inputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
            outputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
            inherit (candidate.resources) cores;
            extraFlags = routeFlags;
          };
      candidateValidate =
        if candidateRoute == null then
          null
        else
          mkPhysicalStage {
            phase = "validate";
            stageName = "validate-${candidate.id}";
            predecessor = candidateRoute;
            inputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
            outputPath = "checkpoints/config_0/shell_routed_c0.dcp";
            inherit (candidate.resources) cores;
            extraFlags = validateFlags;
          };
      candidateGate =
        if candidateValidate == null then
          null
        else
          mkAppValidationResult "validation-${candidate.id}" candidateValidate;
    in
    {
      definition = candidate;
      place = candidatePlace;
      diagnosis = candidateDiagnosis;
      route = candidateRoute;
      validate = candidateValidate;
      gate = candidateGate;
    };
  placementCandidates = builtins.listToAttrs (
    map (candidate: {
      name = candidate.id;
      value = mkPortfolioCandidate candidate;
    }) candidateDefinitions
  );
  placementRecommendation =
    if checkedPlacementPortfolio == null then
      null
    else
      mkPlacementRecommendation {
        pname = "${pname}-placement-recommendation";
        diagnoses = map ({ id, ... }: placementCandidates.${id}.diagnosis) candidateDefinitions;
        policy = checkedPlacementPortfolio.recommendationPolicy;
      };
}
