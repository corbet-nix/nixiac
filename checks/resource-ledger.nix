# SPDX-License-Identifier: MIT OR Apache-2.0
# checks/resource-ledger.nix
#
# The `lib.mkResourceLedger` check group. Pure evaluation over plain data: no NixOS evaluation,
# no build, no cluster. Every validation rule is checked in both directions, starting with the
# valid base fixture so a broken baseline fails first.
{ lib, mkResourceLedger }:

let
  check = name: ok: detail: { inherit name ok detail; };

  baseResources = {
    kinds = [
      "compute"
      "s3-bucket"
      "s3-store"
    ];
    states = [
      "in-use"
      "lent"
      "free"
      "returning"
    ];
    projects = [
      {
        name = "project-alpha";
        what = "demo workload";
      }
    ];
    resource = [
      {
        kind = "compute";
        provider = "provider-a";
        name = "example-host";
        capacity = "2 vCPU, 4 GiB";
        cost = "0 EUR";
        holder = "infra";
        purpose = "control plane";
        since = "2026-01-01";
        state = "in-use";
        evidence = "inventory";
        notes = "primary node";
      }
    ];
  };

  baseS3Stores = {
    store-a = {
      key.scope = "store-wide";
      buckets = [
        {
          name = "bucket-lent";
          purpose = "alpha data";
          key.scope = "bucket-scoped";
        }
        {
          name = "bucket-free";
          purpose = "spare bucket";
        }
        {
          name = "bucket-ret";
          purpose = "retiring bucket";
        }
      ];
      ledger = {
        plan = "plan-a";
        limits = "100 GB";
        cost = "0 EUR";
        evidence = "console";
        notes = "region-1";
        newBucket = "create bucket via admin API";
        buckets = {
          bucket-lent = {
            holder = "project-alpha";
            state = "lent";
            since = "2026-01-02";
            notes = "active";
            content = "backups";
          };
          bucket-free = {
            holder = "free";
            state = "free";
            since = "2026-01-03";
            notes = "ready";
            content = "empty";
          };
          bucket-ret = {
            holder = "project-alpha";
            state = "returning";
            since = "2026-01-04";
            notes = "released after migration.";
            content = "archive";
          };
        };
      };
    };
    store-b = {
      buckets = [
        {
          name = "bucket-nokey";
          purpose = "fallback key test";
        }
      ];
      ledger = {
        plan = "plan-b";
        limits = "10 GB";
        cost = "0 EUR";
        evidence = "invoice";
        holder = "free";
        state = "free";
        since = "2026-01-05";
        buckets = {
          bucket-nokey = {
            holder = "project-alpha";
            state = "lent";
            since = "2026-01-06";
            notes = "minimal";
            content = "logs";
          };
        };
      };
    };
  };

  render =
    args:
    mkResourceLedger (
      {
        inherit lib;
        resources = baseResources;
        s3Stores = baseS3Stores;
      }
      // args
    );

  base = render { };
  baseRow = builtins.head baseResources.resource;
  hasErr = substr: errs: lib.any (lib.hasInfix substr) errs;
  findRow = name: rows: lib.findFirst (r: r.name == name) null rows;

  # Local plain-data scan (matches checks/managed-resource.nix): the ledger output must survive
  # serialisation without carrying derivations, functions, paths, or store context.
  impurePaths =
    prefix: v:
    if builtins.isAttrs v then
      (
        if v ? outPath || v ? drvPath || (v.type or null) == "derivation" then
          [ "${prefix} (a derivation -- reading this fact forces a build)" ]
        else
          lib.concatLists (lib.mapAttrsToList (n: sub: impurePaths "${prefix}.${n}" sub) v)
      )
    else if builtins.isList v then
      lib.concatLists (lib.imap0 (i: sub: impurePaths "${prefix}[${toString i}]" sub) v)
    else if builtins.isFunction v then
      [ "${prefix} (a function)" ]
    else if builtins.isPath v then
      [ "${prefix} (a path -- copies the file into the store)" ]
    else if builtins.isString v && builtins.hasContext v then
      [ "${prefix} (a string carrying store context)" ]
    else
      [ ];

  rowLent = findRow "store-a/bucket-lent" base.rows;
  rowFree = findRow "store-a/bucket-free" base.rows;
  rowNoKey = findRow "store-b/bucket-nokey" base.rows;
  rowStoreB = findRow "store-b" base.rows;

  mdCustom =
    (render {
      gatewayLabel = "example gateway";
    }).markdown;

  mdWithComment =
    (render {
      generatedComment = "GENERATED test";
      intro = ''
        Line one.
        Line two.
      '';
    }).markdown;

  mdNoComment =
    (render {
      generatedComment = null;
      intro = ''
        Line one.
        Line two.
      '';
    }).markdown;

  mdEscaped =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [ (baseRow // { notes = "a|b\nc"; }) ];
      };
    }).markdown;

  noS3 = mkResourceLedger {
    inherit lib;
    resources = baseResources;
  };

  missingEvidence =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [ (builtins.removeAttrs baseRow [ "evidence" ]) ];
      };
    }).errors;

  missingKind =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [ (builtins.removeAttrs baseRow [ "kind" ]) ];
      };
    }).errors;

  badKindErrs =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [ (baseRow // { kind = "tape-drive"; }) ];
      };
    }).errors;

  badStateErrs =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [ (baseRow // { state = "paused"; }) ];
      };
    }).errors;

  badHolderErrs =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [ (baseRow // { holder = "nobody-special"; }) ];
      };
    }).errors;

  freeStateWrongHolder =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [
          (
            baseRow
            // {
              state = "free";
              holder = "project-alpha";
            }
          )
        ];
      };
    }).errors;

  freeHolderWrongState =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [
          (
            baseRow
            // {
              holder = "free";
              state = "lent";
            }
          )
        ];
      };
    }).errors;

  dupErrs =
    (render {
      s3Stores = { };
      resources = baseResources // {
        resource = [
          baseRow
          baseRow
        ];
      };
    }).errors;

  noLedgerStoreErrs =
    (render {
      s3Stores = {
        store-no-ledger = {
          buckets = [ ];
        };
      };
    }).errors;

  missingBucketEntryErrs =
    (render {
      s3Stores = {
        store-a = baseS3Stores.store-a // {
          buckets = baseS3Stores.store-a.buckets ++ [
            {
              name = "bucket-untracked";
              purpose = "missing ledger entry";
            }
          ];
        };
      };
    }).errors;

  orphanBucketErrs =
    (render {
      s3Stores = {
        store-a = baseS3Stores.store-a // {
          ledger = baseS3Stores.store-a.ledger // {
            buckets = baseS3Stores.store-a.ledger.buckets // {
              bucket-ghost = {
                holder = "free";
                state = "free";
                since = "2026-01-07";
                notes = "orphan";
                content = "none";
              };
            };
          };
        };
      };
    }).errors;

  customOwnerOk =
    (render {
      ownerHolder = "platform";
      s3Stores = { };
      resources = baseResources // {
        resource = [ (baseRow // { holder = "platform"; }) ];
      };
    }).errors;

  customOwnerRejectsInfra =
    (render {
      ownerHolder = "platform";
      s3Stores = { };
      resources = baseResources // {
        resource = [ (baseRow // { holder = "infra"; }) ];
      };
    }).errors;

  idxCompute = lib.splitString "| compute | example-host |" mdCustom;
  idxBucket = lib.splitString "| s3-bucket | store-a/bucket-free |" mdCustom;
  idxBucketLent = lib.splitString "| s3-bucket | store-a/bucket-lent |" mdCustom;
  idxBucketRet = lib.splitString "| s3-bucket | store-a/bucket-ret |" mdCustom;
  idxStore = lib.splitString "| s3-store | store-b |" mdCustom;
  posOf =
    needle: hay:
    let
      parts = lib.splitString needle hay;
    in
    if builtins.length parts < 2 then -1 else builtins.stringLength (builtins.head parts);
in
{
  results = [
    # 1. Valid baseline first
    (check "rl/valid-ledger-has-no-errors" (
      base.errors == [ ]
    ) "base valid ledger must return no errors -- got: ${builtins.toJSON base.errors}")

    # 2. Row synthesis and key-scope fallback
    (check "rl/rows-joins-declared-and-s3"
      (
        builtins.length base.rows == 6
        && rowLent != null
        && rowLent.kind == "s3-bucket"
        && lib.hasInfix "key: bucket-scoped" rowLent.notes
        && rowFree != null
        && lib.hasInfix "key: store-wide" rowFree.notes
        && rowNoKey != null
        && lib.hasInfix "key: none declared" rowNoKey.notes
        && rowStoreB != null
        && rowStoreB.kind == "s3-store"
        && rowStoreB.purpose == "no bucket exists"
        && lib.hasInfix "key: none declared" rowStoreB.notes
      )
      "expected 6 rows (1 declared + 4 buckets + 1 store-level) with bucket -> store -> \"none declared\" key scope fallback"
    )

    # 3. Markdown sections, gatewayLabel, Returning soon Condition prefix, counts, sorting, footer
    (check "rl/markdown-renders-sections-and-sorted-table"
      (
        lib.hasInfix "# Resource ledger" mdCustom
        && lib.hasInfix "## Spare S3 right now" mdCustom
        && lib.hasInfix "Free today:" mdCustom
        && lib.hasInfix "- **store-a/bucket-free** (free): plan-a: 100 GB. Cost: 0 EUR." mdCustom
        && lib.hasInfix "- **store-a** (example gateway): 100 GB. create bucket via admin API; key: a scoped user per bucket." mdCustom
        && lib.hasInfix "Returning soon:" mdCustom
        && lib.hasInfix "- **store-a/bucket-ret** (returning): plan-a: 100 GB. Cost: 0 EUR. Condition: released after migration.; content: archive; region-1; key: store-wide." mdCustom
        && !(lib.hasInfix "migration.." mdCustom)
        && lib.hasInfix "## All resources" mdCustom
        && lib.hasInfix "6 rows. By kind: compute 1, s3-bucket 4, s3-store 1. By state: in-use 1, lent 2, free 2, returning 1." mdCustom
        && builtins.length idxCompute == 2
        && builtins.length idxBucket == 2
        && builtins.length idxBucketLent == 2
        && builtins.length idxBucketRet == 2
        && builtins.length idxStore == 2
        &&
          posOf "| compute | example-host |" mdCustom < posOf "| s3-bucket | store-a/bucket-free |" mdCustom
        &&
          posOf "| s3-bucket | store-a/bucket-free |" mdCustom
          < posOf "| s3-bucket | store-a/bucket-lent |" mdCustom
        &&
          posOf "| s3-bucket | store-a/bucket-lent |" mdCustom
          < posOf "| s3-bucket | store-a/bucket-ret |" mdCustom
        && posOf "| s3-bucket | store-a/bucket-ret |" mdCustom < posOf "| s3-store | store-b |" mdCustom
        && lib.hasInfix "Holders: `infra` = the fleet's own use, `free` = nobody; projects: `project-alpha` (demo workload)." mdCustom
      )
      "markdown must render all sections, custom gatewayLabel, Returning soon Condition prefix, counts, sorted rows, and Holders footer"
    )

    # 4. generatedComment present and absent exact layout
    (check "rl/markdown-generated-comment-present-and-absent"
      (
        lib.hasPrefix "# Resource ledger\n\n<!-- GENERATED test -->\n\nLine one.\nLine two.\n\n## Spare S3 right now\n" mdWithComment
        && lib.hasPrefix "# Resource ledger\n\nLine one.\nLine two.\n\n## Spare S3 right now\n" mdNoComment
        && !(lib.hasInfix "<!--" mdNoComment)
      )
      "generatedComment layout must have zero leading spaces and single blank lines when present, and no comment or double blank line when null"
    )

    # 5. Pipe and newline escaping in table cells
    (check "rl/markdown-escapes-pipes-and-newlines" (
      lib.hasInfix "; a/b c |" mdEscaped && !(lib.hasInfix "a|b" mdEscaped)
    ) "table cell must replace '|' with '/' and '\\n' with ' '")

    # 6. Default empty s3Stores
    (check "rl/default-empty-s3-stores-works" (
      noS3.errors == [ ] && builtins.length noS3.rows == 1
    ) "calling mkResourceLedger without s3Stores must succeed with errors == [ ] and 1 row")

    # 7. Missing required fields do not throw (including missing kind)
    (check "rl/missing-field-reported" (
      let
        evEval = builtins.tryEval (builtins.deepSeq missingEvidence true);
        kindEval = builtins.tryEval (builtins.deepSeq missingKind true);
      in
      evEval.success
      && hasErr "field evidence is missing" missingEvidence
      && kindEval.success
      && hasErr "field kind is missing" missingKind
    ) "missing required fields (including kind) must be reported in errors without throwing")

    # 8. Unknown kind
    (check "rl/unknown-kind-reported" (hasErr "unknown kind tape-drive" badKindErrs)
      "unknown kind must be reported -- got: ${builtins.toJSON badKindErrs}"
    )

    # 9. Unknown state
    (check "rl/unknown-state-reported" (hasErr "unknown state paused" badStateErrs)
      "unknown state must be reported -- got: ${builtins.toJSON badStateErrs}"
    )

    # 10. Unknown holder
    (check "rl/unknown-holder-reported"
      (hasErr "holder nobody-special is neither infra, free, unknown nor a declared project" badHolderErrs)
      "unknown holder must be reported -- got: ${builtins.toJSON badHolderErrs}"
    )

    # 11. free state requires free holder
    (check "rl/free-state-requires-free-holder"
      (hasErr "state free needs holder free and the reverse" freeStateWrongHolder)
      "state free with non-free holder must be reported -- got: ${builtins.toJSON freeStateWrongHolder}"
    )

    # 12. free holder requires free state
    (check "rl/free-holder-requires-free-state"
      (hasErr "state free needs holder free and the reverse" freeHolderWrongState)
      "holder free with non-free state must be reported -- got: ${builtins.toJSON freeHolderWrongState}"
    )

    # 13. Duplicate row name
    (check "rl/duplicate-name-reported" (hasErr "duplicate row example-host" dupErrs)
      "duplicate row name must be reported -- got: ${builtins.toJSON dupErrs}"
    )

    # 14. S3 store missing ledger
    (check "rl/s3-store-missing-ledger-reported"
      (hasErr "s3 store-no-ledger: store has no ledger attribute" noLedgerStoreErrs)
      "s3 store without ledger must be reported -- got: ${builtins.toJSON noLedgerStoreErrs}"
    )

    # 15. S3 bucket missing ledger entry
    (check "rl/s3-bucket-missing-ledger-entry-reported"
      (hasErr "s3 store-a/bucket-untracked: bucket has no ledger entry (holder)" missingBucketEntryErrs)
      "s3 bucket without ledger entry must be reported -- got: ${builtins.toJSON missingBucketEntryErrs}"
    )

    # 16. S3 ledger orphan bucket
    (check "rl/s3-ledger-orphan-bucket-reported"
      (hasErr "s3 store-a: ledger names bucket bucket-ghost that the catalog does not declare" orphanBucketErrs)
      "s3 ledger bucket absent from catalog must be reported -- got: ${builtins.toJSON orphanBucketErrs}"
    )

    # 17. Custom ownerHolder enforced in both directions
    (check "rl/custom-owner-holder-enforced" (
      customOwnerOk == [ ]
      && hasErr "holder infra is neither platform, free, unknown nor a declared project" customOwnerRejectsInfra
    ) "ownerHolder = \"platform\" must accept \"platform\" and reject \"infra\"")

    # 18. Plain serialisable data output
    (check "rl/output-is-plain-serialisable-data" (impurePaths "resourceLedger" base == [ ])
      "ledger output must be plain data: ${lib.concatStringsSep ", " (impurePaths "resourceLedger" base)}"
    )

    # 19. Plain-data scan meta-test
    (check "rl/plain-data-scan-catches-a-derivation (meta-test)" (
      impurePaths "decoy" {
        welded = {
          type = "derivation";
          outPath = "/nix/store/decoy";
        };
      } != [ ]
    ) "plain-data scan must catch a derivation-shaped decoy")
  ];
}
