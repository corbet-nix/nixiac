# SPDX-License-Identifier: MIT OR Apache-2.0
# modules/control-plane/render.nix
#
# The derived facts and the rendered objects: `nixiac.helmRelease` (published whether or not
# manifests are rendered) and `nixiac.manifests` (one Provider plus one ProviderConfig per
# provider, with the package:version join, the core-vs-provider API groups, the secret reference,
# and the providerConfigName / namespace / spec-hole joins). Imported (with ./schema.nix and
# ./validation.nix) by ../control-plane.nix.
{ config, lib, ... }:

let
  inherit (lib)
    mkIf
    mkMerge
    ;

  cfg = config.nixiac;

  providerNames = lib.attrNames cfg.providers;

  # ── Read across to the activation module DEFENSIVELY ──────────────────────────────────────────
  # `modules/activation.nix` is exported standalone, so it may or may not be part of this
  # evaluation. `or false` is the family's house rule for reading a sibling's option: a module that
  # reads one keeps working on a consumer that never imported it. It is also the family's known
  # hazard -- a defensive read cannot distinguish "option absent" from "declared and false" -- which
  # is why the Helm values this produces are checked in `checks/` in both states rather than assumed.
  activationEnabled = config.nixiac.activation.enable or false;
in
{
  config = mkMerge [
    # ── Derived facts: published whether or not manifests are rendered ────────────────────────
    {
      nixiac.helmRelease = {
        chart = "crossplane";
        repository = cfg.chartRepository;
        version = if cfg.chartVersion != null then cfg.chartVersion else cfg.version;
        namespace = cfg.namespace;

        # The values that MUST accompany this declaration, not a suggestion of nice ones. The
        # chart's own install creates a permissive activation policy that activates every managed
        # resource kind in every installed provider; with that policy in place, a narrow
        # `nixiac.activation` policy is additive and changes nothing, so the entire footprint
        # mechanism silently does nothing while appearing configured. See modules/activation.nix.
        values = lib.optionalAttrs activationEnabled {
          provider.defaultActivations = [ ];
        };
      };
    }

    # ── Rendering ──────────────────────────────────────────────────────────────────────────────
    (mkIf cfg.enable {
      # Branched on the enum rather than assuming its one member, so that adding a second control
      # plane to `controlPlane` cannot produce a declaration that validates and renders nothing.
      # The assertion above is the readable failure; this is the one that survives an evaluator
      # which does not enforce assertions at all.
      nixiac.manifests =
        if cfg.controlPlane != "crossplane" then
          throw ''
            nixiac.controlPlane = "${toString cfg.controlPlane}" has no renderer in this repo.
            See the matching assertion in modules/control-plane.nix: adding an enum member is half
            the change, and the objects that member should render are the other half.
          ''
        else
          lib.listToAttrs (
            lib.concatMap (
              n:
              let
                p = cfg.providers.${n};

                # A second, redundant-looking guard on top of the assertions above, and deliberately
                # not redundant: nixiac's modules are meant to be evaluated by things that are not
                # NixOS (a GitOps renderer, a plain `lib.evalModules`), and `config.assertions` is a
                # passive list that only becomes an error when something chooses to enforce it. An
                # evaluator that does not would otherwise interpolate `null` into a package reference
                # and render `"null:null"`, or drop the provider silently. Neither is acceptable, so
                # the render itself refuses.
                complete =
                  p.package != null
                  && p.version != null
                  && p.providerConfigApiVersion != null
                  && p.credentialsSecret != null;

                require =
                  v:
                  if complete then
                    v
                  else
                    throw ''
                      nixiac.providers.${n} cannot be rendered: package/version/providerConfigApiVersion/credentialsSecret
                      must all be set. If you are seeing this instead of nixiac's own assertion messages,
                      the evaluator in use does not enforce `config.assertions` -- read them out of
                      `config.assertions` directly for the full explanation of each field.
                    '';
              in
              map
                (entry: {
                  inherit (entry) name;
                  value = require entry.value;
                })
                [
                  {
                    name = "provider-${n}";
                    value = {
                      # `pkg.crossplane.io/v1` is hardcoded, and the contrast with
                      # `providerConfigApiVersion` is the point: `Provider` is a CORE Crossplane type, so
                      # its group follows from the pinned core version and this module can know it. A
                      # ProviderConfig's group is chosen by each provider, so this module cannot, and asks.
                      apiVersion = "pkg.crossplane.io/v1";
                      kind = "Provider";
                      metadata.name = n;
                      spec.package = "${p.package}:${p.version}";
                    };
                  }
                  {
                    name = "providerconfig-${n}";
                    value = {
                      apiVersion = p.providerConfigApiVersion;
                      kind = "ProviderConfig";
                      metadata = {
                        name = p.providerConfigName;
                      }
                      // lib.optionalAttrs (p.providerConfigNamespace != null) {
                        namespace = p.providerConfigNamespace;
                      };
                      spec = p.providerConfigSpec // {
                        # `source = "Secret"` is the only credentials source nixiac renders. See
                        # `credentialsSecret`'s own description and experiments #001 for the honest gap.
                        credentials = {
                          source = "Secret";
                          secretRef = {
                            inherit (p.credentialsSecret) name namespace key;
                          };
                        };
                      };
                    };
                  }
                ]
            ) providerNames
          );
    })
  ];
}
