# SPDX-License-Identifier: MIT OR Apache-2.0
# modules/control-plane/validation.nix
#
# The eval-time assertions: the version and chart pin, the duplicate-package rule, the required
# credential REFERENCE and its completeness, the required ProviderConfig API group, the
# `providerConfigSpec` credentials shadow ban, and the intent gate on both inverted defaults.
# Validation runs for anything DECLARED, whether or not `enable` is set. Proven in both
# directions in checks/control-plane.nix. Imported (with ./schema.nix and ./render.nix) by
# ../control-plane.nix.
{ config, lib, ... }:

let
  inherit (lib)
    mkIf
    ;

  cfg = config.nixiac;
  actions = import ../../lib/management-actions.nix { };

  blank = s: !(builtins.isString s) || builtins.match "[[:space:]]*" s != null;

  # A pinned version is a concrete three-component release, optionally with a pre-release or build
  # suffix, optionally `v`-prefixed. Everything else -- "latest", "stable", "main", a bare major,
  # a bare major.minor -- is a moving target: it resolves to a different artifact tomorrow while
  # the declaration reads identically.
  isPinned =
    v: !(blank v) && builtins.match "v?[0-9]+\\.[0-9]+\\.[0-9]+([-+][A-Za-z0-9.+-]+)?" v != null;

  # A package reference must carry no tag or digest of its own, because the version belongs in
  # `version`. Split on "/" and inspect only the LAST segment, so a registry host with a port
  # (`registry.example:5000/org/pkg`) is not mistaken for a tag.
  lastSegment = p: lib.last (lib.splitString "/" p);
  packageCarriesTag =
    p: !(blank p) && (lib.hasInfix ":" (lastSegment p) || lib.hasInfix "@" (lastSegment p));

  # `group/version`, both halves non-empty. A ProviderConfig's API group is chosen by the provider,
  # not by Crossplane, so this is the one field in this module that can only be read off the
  # installed CRDs -- see its own description.
  isApiVersion =
    v:
    !(blank v)
    && (
      let
        parts = lib.splitString "/" v;
      in
      lib.length parts == 2 && !(blank (lib.elemAt parts 0)) && !(blank (lib.elemAt parts 1))
    );

  providerNames = lib.attrNames cfg.providers;

  # ── The duplicate-package check, and the forcing gotcha it inherits ────────────────────────────
  # `lib.unique`'s fold compares each element against a GROWING accumulator, so the FIRST element --
  # and, in a table with exactly one provider, the ONLY element -- is compared against an empty list,
  # which answers without ever forcing the element. Left alone that means a lone provider's
  # `package` string is never actually forced by this check, and a table with one entry gets a
  # comparison that is structurally incapable of looking at it. `deepSeq` closes it directly. The
  # same gap, and the same fix, as nixstorage's own disk table -- recorded here rather than
  # rediscovered.
  packages = map (n: cfg.providers.${n}.package) providerNames;
  allPackagesForced = builtins.deepSeq packages true;
  declaredPackages = lib.filter (p: p != null) packages;
  duplicatePackages = lib.filter (p: lib.count (q: q == p) declaredPackages > 1) (
    lib.unique declaredPackages
  );

  # ── The intent gate ───────────────────────────────────────────────────────────────────────────
  # Every management action except `Observe`, plus `deletionPolicy = "Delete"`, requires a written
  # reason. See lib/management-actions.nix's header for what each action actually does to a resource
  # that already exists, and the `defaults` descriptions below for why the reason is a sentence
  # rather than a boolean.
  dangerousDefaultActions = lib.filter (
    a: lib.elem a actions.intentRequired
  ) cfg.defaults.managementPolicies;
  illegalDefaultActions = lib.filter (a: !(lib.elem a actions.legal)) cfg.defaults.managementPolicies;

  # Same reflow-and-explain helper lib/managed-resource.nix uses, reading the SAME table -- the
  # whole reason that table is a file and not two inline enums. A wrong action name gets told what
  # to write instead, not merely that it is wrong.
  oneLine = s: lib.concatStringsSep " " (lib.filter (l: l != "") (lib.splitString "\n" s));
  illegalActionDetail =
    a:
    if actions.rejected ? ${a} then
      "  \"${a}\": ${oneLine actions.rejected.${a}}"
    else
      "  \"${a}\": not a member of the managementPolicies enum.";
  destructiveDeletionDefault = cfg.defaults.deletionPolicy == "Delete";
  acknowledged = !(blank cfg.defaults.acknowledgeDangerousDefaults);
in
{
  # ── Validation: runs for anything DECLARED, whether or not `enable` is set ─────────────────
  config = mkIf (cfg.enable || cfg.providers != { }) {
    assertions = [
      {
        # Not a tautology, and the one assertion here that is about THIS REPO rather than about
        # a declaration. `controlPlane` is an enum so that a second control plane is an addition
        # rather than a rewrite of every consumer's condition -- but adding an enum member is
        # only half of that work, and the other half is a renderer in this file. Without this
        # assertion, adding a member would produce a declaration that validates, renders
        # nothing, and looks installed. It is also what FORCES the enum: nothing else in this
        # module reads `controlPlane`, and an option nothing forces is an option whose type is
        # never checked (the same class of gap `deepSeq` closes for the package list above).
        assertion = cfg.controlPlane == "crossplane";
        message = ''
          nixiac.controlPlane = "${toString cfg.controlPlane}" is declared, but this version of
          nixiac has no renderer for it -- see the `nixiac.manifests` branch in
          modules/control-plane.nix. Adding a member to the enum is half the change; the other
          half is the objects that member should render.
        '';
      }

      {
        assertion = cfg.version != null;
        message = ''
          nixiac.version is unset. The control-plane version has no default here on purpose: a
          version this repo chose would be one nobody tested against this consumer, and it would
          go stale without anything saying so. Pin the release you have actually run.
        '';
      }

      {
        assertion = cfg.version == null || isPinned cfg.version;
        message = ''
          nixiac.version = "${toString cfg.version}" is not a pinned release.

          Expected a concrete three-component version, optionally `v`-prefixed and optionally
          with a pre-release suffix (e.g. "v2.3.4", "2.3.4", "v2.3.4-rc.1"). Rejected:
          "latest", "stable", a branch name, a bare major ("v2"), a bare major.minor ("v2.3").

          A control plane reconciles live cloud resources on a timer. Unpinned, it upgrades
          itself between two reconciles -- new CRD conversion behaviour, new reconciler, new
          defaults -- under resources already in production, and nothing recorded what it
          upgraded FROM, so there is nothing to roll back to.
        '';
      }

      {
        assertion = cfg.chartVersion == null || isPinned cfg.chartVersion;
        message = ''
          nixiac.chartVersion = "${toString cfg.chartVersion}" is not a pinned release. Same
          rule and same reason as nixiac.version -- a moving chart version installs a moving
          application version, through a field nobody thinks of as a version.
        '';
      }

      {
        assertion = allPackagesForced && duplicatePackages == [ ];
        message = ''
          nixiac.providers: the same package is declared under more than one name:
          ${lib.concatStringsSep "\n" (map (p: "  ${p}") duplicatePackages)}

          One package, one name. Two names for one package means two Provider objects racing to
          install the same controller, and if the two entries also disagree about `version` the
          cluster ends up with whichever revision won -- with both declarations still reading as
          though they were honoured.

          Note that a family base package and its service packages are DIFFERENT packages and
          are meant to be declared separately; this only fires on a genuine duplicate.
        '';
      }

      {
        assertion = cfg.defaults.managementPolicies != [ ];
        message = ''
          nixiac.defaults.managementPolicies is empty. An empty list declares no actions at
          all -- not even Observe -- so every resource inheriting it reads nothing, publishes no
          `status.atProvider`, and is indistinguishable from a typo. The safe minimum, and this
          option's own default, is [ "Observe" ].
        '';
      }

      {
        assertion = illegalDefaultActions == [ ];
        message = ''
          nixiac.defaults.managementPolicies contains value(s) the API server rejects:
          ${lib.concatStringsSep "\n" (map illegalActionDetail illegalDefaultActions)}
          The accepted set is exactly: ${lib.concatStringsSep ", " actions.legal}.

          Caught here rather than at apply time because an unknown enum member fails inside a
          controller in a cluster -- long after the manifest rendered, committed and synced
          cleanly -- while whoever wrote it believes they asked for the behaviour the name
          suggests.
        '';
      }

      {
        assertion = dangerousDefaultActions == [ ] || acknowledged;
        message = ''
          nixiac.defaults.managementPolicies asks for ${lib.concatStringsSep ", " dangerousDefaultActions},
          and nixiac.defaults.acknowledgeDangerousDefaults is unset.

          `Observe` is the only action nixiac applies without a written reason, because it is the
          only one that cannot change or destroy a resource that already exists. Everything else
          either converges the live resource to a hand-transcribed spec on the next reconcile
          (Create/Update/*), destroys it when its declaration goes away (Delete), or rewrites
          your own spec to match reality so a wrong declaration looks correct (LateInitialize).

          This is the GLOBAL default, so turning it off makes every rendered resource
          dangerous at once. Prefer per-resource `acknowledgeDangerous` in
          `lib.mkManagedResource`. If the global default is genuinely right, write a
          sentence here saying why.
        '';
      }

      {
        assertion = !destructiveDeletionDefault || acknowledged;
        message = ''
          nixiac.defaults.deletionPolicy = "Delete" and
          nixiac.defaults.acknowledgeDangerousDefaults is unset.

          `Delete` decides what happens to real cloud resources when their DECLARATIONS go
          away -- and declarations go away for reasons unrelated to intent: a rename, a
          refactor, a file moved between directories, a GitOps prune of a path that stopped
          being rendered. As a global default, this makes every one of those events
          destructive for every resource at once.

          Write a sentence in acknowledgeDangerousDefaults saying why this control plane owns
          the lifecycle of everything it renders -- or leave the default "Orphan" and let the
          individual resources that genuinely need destroying ask for it themselves.
        '';
      }
    ]
    ++ lib.concatMap (
      n:
      let
        p = cfg.providers.${n};
      in
      [
        {
          assertion = p.package != null;
          message = ''
            nixiac.providers.${n}.package is unset. A provider with no package is a Provider
            object with nothing to install: it applies cleanly and then does nothing, which
            from outside looks like "the provider is starting".
          '';
        }
        {
          assertion = p.package == null || !(packageCarriesTag p.package);
          message = ''
            nixiac.providers.${n}.package = "${toString p.package}" carries its own tag or
            digest. Put the version in `nixiac.providers.${n}.version` instead -- this module
            joins them as `package:version`.

            Two places to write one version is two places for it to drift, and the copy
            inside the package string is the one the cluster obeys while the one in `version`
            is the one a human reads.
          '';
        }
        {
          assertion = isPinned p.version;
          message = ''
            nixiac.providers.${n}.version = "${toString p.version}" is not a pinned release.

            Expected a concrete three-component version (e.g. "v2.6.0"). Rejected: unset,
            "latest", "stable", a branch name, a bare major, a bare major.minor.

            A provider is what translates this consumer's declarations into API calls.
            Unpinned, it is replaced under a running control plane by whatever a moving tag
            resolves to -- new CRD surface, new field defaults, new reconciler -- against
            resources already in production.

            ⚠ A well-shaped version string is not a version that EXISTS: no registry can be
            consulted at eval time. Confirm the release is published before pinning it.
          '';
        }
        {
          assertion = isApiVersion p.providerConfigApiVersion;
          message = ''
            nixiac.providers.${n}.providerConfigApiVersion = "${toString p.providerConfigApiVersion}"
            is not a `group/version` pair.

            This is the one field nixiac cannot derive: `ProviderConfig` is defined by each
            provider's own CRDs and its API group is chosen by that provider, not by
            Crossplane. A guessed group renders an object the API server rejects as an unknown
            kind -- at apply time, after the manifest rendered, committed and synced cleanly.

            Read it off the installed provider: `kubectl get crd -o name | grep providerconfig`
            for the group, `kubectl explain providerconfig` for the served version.
          '';
        }
        {
          assertion = p.credentialsSecret != null;
          message = ''
            nixiac.providers.${n}.credentialsSecret is unset.

            A ProviderConfig with no credentials is accepted by the API server and fails at
            RECONCILE time, inside a controller log. The visible symptom is not "the provider
            is down" -- it is that the resources this provider manages quietly stop being
            observed, which looks like nothing at all from outside the cluster. Fail here
            instead: this is the one place the mistake is cheap.

            Credentials are referenced, never held: give a Secret name, its namespace, and
            the key inside it.
          '';
        }
        {
          assertion =
            p.credentialsSecret == null
            || (
              !(blank p.credentialsSecret.name)
              && !(blank p.credentialsSecret.namespace)
              && !(blank p.credentialsSecret.key)
            );
          message = ''
            nixiac.providers.${n}.credentialsSecret is incomplete: ${
              lib.concatStringsSep ", " (
                lib.optional (blank p.credentialsSecret.name) "name"
                ++ lib.optional (blank p.credentialsSecret.namespace) "namespace"
                ++ lib.optional (blank p.credentialsSecret.key) "key"
              )
            } missing or blank.

            A partial secret reference is worse than none: it renders a ProviderConfig that
            looks wired up and resolves to nothing, so the failure surfaces only as resources
            that stopped being observed. All three parts are required, and none is defaulted --
            a guessed namespace resolves against wherever Crossplane happens to run rather
            than wherever credentials are actually kept, and a guessed key silently selects
            the wrong entry of a multi-key Secret.
          '';
        }
        {
          assertion = !(p.providerConfigSpec ? credentials);
          message = ''
            nixiac.providers.${n}.providerConfigSpec sets `credentials`, which this module
            renders from `credentialsSecret`. One of the two definitions would win silently.
            Put the Secret reference in `credentialsSecret` -- that is the field the
            "credentials are references, never values" guarantee is checked against.
          '';
        }
      ]
    ) providerNames;
  };
}
