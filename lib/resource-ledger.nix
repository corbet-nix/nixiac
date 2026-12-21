# SPDX-License-Identifier: MIT OR Apache-2.0
# lib/resource-ledger.nix
#
# Pure-Nix resource ledger synthesizer, validator, and Markdown renderer.
# Takes only `lib` and plain data; no `pkgs`, no derivations, no private values.
{
  lib,
  resources,
  s3Stores ? { },
  ownerHolder ? "infra",
  ownerHolderDescription ? "the fleet's own use",
  gatewayLabel ? "self-hosted gateway",
  title ? "Resource ledger",
  generatedComment ? null,
  intro ? ''
    Resources are lent to projects and return as `free` when no longer held.
  '',
}:
let
  kinds = resources.kinds or [ ];
  states = resources.states or [ ];
  projects = resources.projects or [ ];
  projectNames = map (p: p.name) projects;

  keyScope = store: b: b.key.scope or store.key.scope or "none declared";

  s3Rows = lib.concatMap (
    sn:
    let
      store = s3Stores.${sn};
      l = store.ledger or { };
      perBucket = l.buckets or { };
      bucketRows = lib.concatMap (
        b:
        let
          e = perBucket.${b.name} or null;
        in
        lib.optional (e != null) {
          kind = "s3-bucket";
          provider = sn;
          name = "${sn}/${b.name}";
          capacity = "${l.plan}: ${l.limits}";
          inherit (l) cost evidence;
          inherit (e) holder state since;
          purpose = "${b.purpose}";
          notes = lib.concatStringsSep "; " (
            lib.filter (x: x != "") [
              e.notes
              "content: ${e.content}"
              (l.notes or "")
              "key: ${keyScope store b}"
            ]
          );
        }
      ) (store.buckets or [ ]);
      storeRows = lib.optional (l ? holder) {
        kind = "s3-store";
        provider = sn;
        name = sn;
        capacity = "${l.plan}: ${l.limits}";
        inherit (l)
          cost
          holder
          state
          since
          evidence
          ;
        purpose = "no bucket exists";
        notes = lib.concatStringsSep "; " (
          lib.filter (x: x != "") [
            (l.notes or "")
            "key: ${store.key.scope or "none declared"}"
          ]
        );
      };
    in
    bucketRows ++ storeRows
  ) (builtins.attrNames s3Stores);

  rows = (resources.resource or [ ]) ++ s3Rows;

  fields = [
    "kind"
    "provider"
    "name"
    "capacity"
    "cost"
    "holder"
    "purpose"
    "since"
    "state"
    "evidence"
    "notes"
  ];

  missingFields = lib.concatMap (
    r:
    lib.concatMap (
      f: lib.optional (!(builtins.hasAttr f r)) "${r.name or "?"}: field ${f} is missing"
    ) fields
  ) rows;

  badKind = lib.concatMap (
    r:
    lib.optional (
      builtins.hasAttr "kind" r && !(lib.elem r.kind kinds)
    ) "${r.name or "?"}: unknown kind ${toString r.kind}"
  ) rows;

  badState = lib.concatMap (
    r:
    lib.optional (
      builtins.hasAttr "state" r && !(lib.elem r.state states)
    ) "${r.name or "?"}: unknown state ${toString r.state}"
  ) rows;

  allowedHolders = [
    ownerHolder
    "free"
    "unknown"
  ]
  ++ projectNames;

  badHolder = lib.concatMap (
    r:
    lib.optional (builtins.hasAttr "holder" r && !(lib.elem r.holder allowedHolders))
      "${r.name or "?"}: holder ${toString r.holder} is neither ${ownerHolder}, free, unknown nor a declared project"
  ) rows;

  freeMismatch = lib.concatMap (
    r:
    lib.optional (
      builtins.hasAttr "state" r
      && builtins.hasAttr "holder" r
      && (r.state == "free") != (r.holder == "free")
    ) "${r.name or "?"}: state free needs holder free and the reverse"
  ) rows;

  names = map (r: r.name) (lib.filter (builtins.hasAttr "name") rows);
  dupes = lib.concatMap (n: lib.optional (lib.count (x: x == n) names > 1) "duplicate row ${n}") (
    lib.unique names
  );

  s3Gaps = lib.concatMap (
    sn:
    let
      store = s3Stores.${sn};
      have = builtins.attrNames ((store.ledger or { }).buckets or { });
      want = map (b: b.name) (store.buckets or [ ]);
      missing = map (b: "s3 ${sn}/${b}: bucket has no ledger entry (holder)") (
        lib.subtractLists have want
      );
      orphan = map (b: "s3 ${sn}: ledger names bucket ${b} that the catalog does not declare") (
        lib.subtractLists want have
      );
      noLedger = lib.optional (!(store ? ledger)) "s3 ${sn}: store has no ledger attribute";
    in
    missing ++ orphan ++ noLedger
  ) (builtins.attrNames s3Stores);

  errors = missingFields ++ badKind ++ badState ++ badHolder ++ freeMismatch ++ dupes ++ s3Gaps;

  cell = s: lib.replaceStrings [ "|" "\n" ] [ "/" " " ] (toString s);
  isS3 = r: lib.hasPrefix "s3-" r.kind;
  sorted = lib.sort (a: b: if a.kind != b.kind then a.kind < b.kind else a.name < b.name) rows;
  row =
    r:
    "| ${cell r.kind} | ${cell r.name} | ${cell r.capacity} | ${cell r.cost} | ${cell r.holder} | ${cell r.state} | ${cell r.since} | ${cell r.purpose} | ${cell r.evidence}${
      if r.notes == "" then "" else "; " + cell r.notes
    } |";
  spareLine =
    r:
    "- **${r.name}** (${r.state}): ${r.capacity}. Cost: ${r.cost}. ${
      if r.state == "returning" then "Condition: " else ""
    }${lib.removeSuffix "." r.notes}.";
  spareNow = lib.filter (r: isS3 r && r.state == "free") sorted;
  spareSoon = lib.filter (r: isS3 r && r.state == "returning") sorted;
  gateways = lib.concatMap (
    sn:
    let
      l = s3Stores.${sn}.ledger or { };
    in
    lib.optional (
      l ? newBucket
    ) "- **${sn}** (${gatewayLabel}): ${l.limits}. ${l.newBucket}; key: a scoped user per bucket."
  ) (builtins.attrNames s3Stores);
  count = pred: toString (builtins.length (lib.filter pred rows));
  perKind = lib.concatMapStringsSep ", " (k: "${k} ${count (r: r.kind == k)}") kinds;
  perState = lib.concatMapStringsSep ", " (s: "${s} ${count (r: r.state == s)}") states;
  introTrimmed = lib.removeSuffix "\n" intro;
  header = lib.concatStringsSep "\n" (
    [
      "# ${title}"
      ""
    ]
    ++ lib.optionals (generatedComment != null) [
      "<!-- ${generatedComment} -->"
      ""
    ]
    ++ [
      introTrimmed
    ]
  );

  markdown = ''
    ${header}

    ## Spare S3 right now

    Free today:

    ${lib.concatStringsSep "\n" (map spareLine spareNow ++ gateways)}

    Returning soon:

    ${lib.concatStringsSep "\n" (map spareLine spareSoon)}

    ## All resources

    ${toString (builtins.length rows)} rows. By kind: ${perKind}. By state: ${perState}.

    | Kind | Name | Capacity / limits | Cost | Holder | State | Since | Purpose | Evidence / notes |
    |---|---|---|---|---|---|---|---|---|
    ${lib.concatStringsSep "\n" (map row sorted)}

    Holders: `${ownerHolder}` = ${ownerHolderDescription}, `free` = nobody; projects: ${
      lib.concatMapStringsSep ", " (p: "`${p.name}` (${p.what})") projects
    }.
  '';
in
{
  inherit rows errors markdown;
}
