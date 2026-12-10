# SPDX-License-Identifier: MIT OR Apache-2.0
# modules/control-plane/schema.nix
#
# The `nixiac.*` option declarations: the control-plane selector, the version and chart pin,
# the namespace, and the derived read-only installer facts. The provider table lives in
# ./schema-providers.nix and the two inverted defaults every managed resource inherits in
# ./schema-defaults.nix, spliced below in their original positions. Declarations only --
# validation lives in ./validation.nix, derived facts and rendering in ./render.nix. Imported
# (with those) by ../control-plane.nix, which is the path `nixosModules.controlPlane` names.
#
# ── THE VERSION PIN IS NOT TIDINESS ─────────────────────────────────────────────────────────────
#
# `version` and every `providers.<name>.version` are asserted to be a concrete release, never
# "latest" and never a branch. A control plane is the thing that reconciles a consumer's live cloud
# resources on a timer; an unpinned one upgrades itself, unattended, between two reconciles, with a
# new provider CRD surface and a new reconciler underneath resources that are already in production.
# There is no rollback for "the version changed while nobody was looking", because nothing recorded
# which version it changed from.
#
# ⚠ AND A NAMED SUCCESSOR IS NOT A PUBLISHED ONE. Verified against the upstream repositories: at least one provider
# repository that an ARCHIVED provider's own README names as its official replacement had, at the time
# of the check, zero git tags, zero releases, and no package published under any registry -- while
# being actively maintained enough to keep taking dependency-bump commits. A populated source tree
# is not a version you can pin. Check that a release exists before writing one down here, because
# `version` accepts any well-shaped string and a registry cannot be consulted at eval time.
{ lib, ... }:

let
  inherit (lib)
    mkOption
    types
    ;

  providerParts = import ./schema-providers.nix { inherit lib; };

  defaultsOptions = import ./schema-defaults.nix {
    inherit lib;
    actions = import ../../lib/management-actions.nix { };
  };
in
{
  options.nixiac = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Render this control plane's manifests into `nixiac.manifests`.

        Most pure-data modules in this family have no `enable` at all -- the act of importing the
        file is the toggle, because there is nothing running to turn on. This one earns one: the
        attrset it produces is handed to a GitOps renderer, so a non-empty `nixiac.manifests` is
        the difference between a validated declaration and a control plane being installed into a
        live cluster on the next sync.

        Turning it off does NOT turn off validation. Every assertion in this module still fires for
        any provider that has been declared, enabled or not -- an example, or a half-finished
        declaration, that gets the data and none of the safety is precisely the wrong thing to
        teach.
      '';
    };

    controlPlane = mkOption {
      type = types.enum [ "crossplane" ];
      default = "crossplane";
      description = ''
        Which control plane this consumer's infrastructure-as-code layer runs on.

        An enum with exactly one member today, and an enum on purpose rather than a boolean or an
        implicit assumption. A second control plane then arrives as an ADDITION to this list, and
        every consumer that branches on `controlPlane == "crossplane"` keeps saying what it already
        said. The alternative -- a `useCrossplane` boolean, or no option at all -- makes the second
        one a rewrite of every condition in every consumer, and boolean conditions do not survive
        that: `if !useCrossplane` silently becomes "the other one" the moment there are three.
      '';
    };

    version = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "v2.3.4";
      description = ''
        The pinned control-plane release. Asserted to be a concrete three-component version --
        "latest", "stable", a branch name, a bare major or a bare `major.minor` are all rejected.

        What breaks without a pin: the control plane is the component that reconciles live cloud
        resources on a timer. Unpinned, it replaces itself between two reconciles with whatever a
        moving tag resolves to that hour -- new CRD conversion behaviour, new reconciler semantics,
        new defaults -- underneath resources that are already in production, and with nothing
        recording which version it replaced. "Roll back to what was running yesterday" has no
        answer, because the declaration never said.

        No default. A version this repo picked would be a version nobody tested against this
        consumer, and it would go stale silently -- see `nixiac.chartVersion` for the one place a
        default is derived, and why even that one is overridable.
      '';
    };

    chartVersion = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "v2.3.4";
      description = ''
        The Helm chart version for the control plane, when it differs from `version`. `null` (the
        default) means "the same as `version`", which holds while the chart is released in lockstep
        with the application it installs.

        This option exists because that lockstep is a convention, not a guarantee, and the failure
        when it breaks is a chart that renders one application version while the declaration --
        and everything reading it -- says another. Two facts that must agree and cannot be checked
        against each other at eval time deserve two fields, with the derivation as the default and
        the override available.
      '';
    };

    chartRepository = mkOption {
      type = types.str;
      default = "https://charts.crossplane.io/stable";
      description = ''
        Helm repository the control-plane chart is fetched from, published as a fact for whatever
        actually performs the install.

        Override it to a mirror, or to a vendored copy -- both are ordinary, and a vendored chart
        tarball is the stricter choice because it removes a network dependency from a deploy. What
        must NOT happen is repointing this at a rolling channel (a `master`/`main` chart stream):
        that reintroduces exactly the unpinned upgrade `version` exists to prevent, through a field
        nobody thinks of as a version.
      '';
    };

    namespace = mkOption {
      type = types.str;
      default = "crossplane-system";
      description = ''
        Namespace the control plane itself runs in. Defaulted -- unusually for this family, which
        avoids guessed defaults -- because this specific value is the upstream chart's own
        convention and every piece of third-party documentation, every `kubectl` example and every
        support answer assumes it. Deviating is legal and occasionally necessary; doing it silently
        means every diagnostic command anyone pastes from anywhere looks in the wrong place.

        This is NOT a default for where credentials live: see `providers.<name>.credentialsSecret`
        for why that namespace is required explicitly instead of being derived from this one.
      '';
    };

    providers = providerParts.providersOption;

    defaults = defaultsOptions;

    helmRelease = mkOption {
      type = types.attrs;
      readOnly = true;
      # NO `default`, deliberately, and it is not an oversight: with `readOnly = true` a default
      # counts as one definition and this module's own unconditional assignment counts as a second,
      # so declaring one turns every evaluation into "the option is read-only, but it's set multiple
      # times". Measured against a minimal two-line module before it was understood.
      # There is no case where the default would be reached anyway -- the assignment below is
      # unconditional, precisely so a consumer can read these facts whether or not `enable` is set.
      description = ''
        Derived, read-only: the facts an installer needs to put this control plane on a cluster --
        chart name, repository, version, namespace, and the values that must accompany the rest of
        this declaration.

        Published as data rather than performed, because nixiac does not install anything: whatever
        already turns declarations into cluster state reads these fields by name. The reason it
        exists at all instead of leaving the consumer to retype four strings is `values`: when
        `nixiac.activation` is enabled, the chart MUST be installed with the permissive default
        activation policy disabled, or the whole footprint mechanism silently does nothing (see
        that module's own header). A footprint discipline that depends on two independently
        maintained declarations agreeing is one that will eventually stop being true.
      '';
    };
  };
}
