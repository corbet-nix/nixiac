# SPDX-License-Identifier: MIT OR Apache-2.0
# modules/control-plane/schema-providers.nix
#
# The provider-table half of ./schema.nix's option inventory, moved here verbatim: the
# `credentialsSecret` submodule, the per-provider submodule, and the `providers` option
# itself. No option was added, removed, renamed, retyped, or re-defaulted in the move.
# Imported by ./schema.nix, which splices `providersOption` into `options.nixiac` in its
# original position (after `namespace`, before `defaults`).

{ lib }:

let
  inherit (lib)
    mkOption
    types
    ;

  credentialsSecretModule = { ... }: {
    options = {
      name = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "example-cloud-credentials";
        description = ''
          Name of the Kubernetes Secret holding this provider's credentials. A REFERENCE: nixiac
          renders the name into a ProviderConfig and never reads, holds, or templates the value.

          No default, because a defaulted Secret name is a ProviderConfig that points at a Secret
          nobody created. The provider then fails authentication on every reconcile, and it fails
          it inside a controller log -- the resources it manages simply stop being observed, with no
          signal anywhere a human is looking.
        '';
      };

      namespace = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "crossplane-system";
        description = ''
          Namespace of that Secret. Required explicitly, and deliberately NOT defaulted to
          `nixiac.namespace`: a ProviderConfig's `secretRef` is resolved by the provider's own
          controller, not by the client that applied it, so a namespace guessed from where
          Crossplane happens to run resolves to nothing the moment credentials are kept somewhere
          else -- which is the normal arrangement wherever a secrets operator owns them.
        '';
      };

      key = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "credentials";
        description = ''
          Which key inside that Secret carries the credential. Required, with no default, because
          Secrets routinely hold several keys and the wrong one is not an error anywhere: the
          provider reads bytes, fails to parse or fails to authenticate with them, and reports it
          in its own log. A defaulted key turns "wrong entry selected" into a silent auth failure.
        '';
      };
    };
  };

  providerModule = { name, ... }: {
    options = {
      package = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "xpkg.crossplane.io/example-org/provider-example-cloud";
        description = ''
          The provider package reference, WITHOUT a tag or digest -- the version belongs in
          `version` and this module joins the two. A reference that carries its own `:tag` is
          rejected: two places to write a version is two places for it to drift, and the copy
          inside the string is the one that wins while the one a human reads in `version` is the
          one they believe.

          ⚠ REGISTRY AND VOCABULARY TRAP, both worth getting right in a declaration that outlives
          the person who wrote it. Since early 2025 the term "Official Provider" refers
          specifically to a paid-subscription build published under one vendor's own registry
          namespace. The freely published build of the SAME source, under the community
          organisation's namespace, is by that vendor's current vocabulary a "Community Provider" --
          same maintainers, same quality bar, no subscription. Point this at the community
          namespace unless a subscription is actually in play, and do not describe either as
          "official" in a comment: the word now means something specific and something else.

          ⚠ MONOLITHIC PROVIDER PACKAGES ARE GONE, not merely discouraged. Support for them ended
          2024-06-12; the installable form for the large clouds is a `provider-family-<cloud>`
          base package (which owns the shared ProviderConfig type) plus one package per service
          group. That split exists because a single monolithic provider installed more than 900
          CRDs by itself and could leave a control plane's API unresponsive for up to an hour
          during the resulting scale-up. Declare the family base package and only the service
          packages actually used -- see `nixiac.activation` for the second, finer mechanism that
          also matters, and `studies/crd-footprint.md` for the numbers.
        '';
      };

      version = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "v2.6.0";
        description = ''
          The exact provider release to install, joined to `package` as `package:version`. Asserted
          to be a concrete three-component release: "latest", "stable", a branch name, a bare major
          or a bare `major.minor` are all rejected.

          What breaks without the pin: a provider is the component that translates this consumer's
          declarations into API calls. An unpinned one is replaced under a running control plane by
          whatever the registry tag points at that hour -- new CRD surface, new field defaults, new
          reconciler -- against resources that are already in production, with nothing recording
          what it was replaced from.

          ⚠ Verify the release EXISTS before writing it here. This option accepts any well-shaped
          string and no registry can be consulted at eval time. Verified against the upstream repositories: a provider
          repository named as the official successor to an archived one had, at the time of
          the check, zero tags and zero releases despite an actively maintained source tree. "The repo is the
          successor" and "there is a version to pin" are different claims.
        '';
      };

      providerConfigApiVersion = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "example-cloud.crossplane.io/v1beta1";
        description = ''
          The `apiVersion` of THIS provider's own ProviderConfig kind, as `group/version`.

          Required, with no default, and this is the one field in the module nixiac genuinely
          cannot derive: `Provider` is a core Crossplane type whose group follows from the pinned
          core version, but `ProviderConfig` is defined by each provider's own CRDs and its API
          group is chosen by that provider. There is no registry to consult at eval time and
          guessing produces an object the API server rejects as an unknown kind -- at apply time,
          after the manifest has rendered, committed and synced cleanly.

          Read it off the installed provider instead of inferring it from the package name:
          `kubectl get crd -o name | grep providerconfig` names the group, and
          `kubectl explain providerconfig` names the served version.
        '';
      };

      providerConfigName = mkOption {
        type = types.str;
        default = name;
        defaultText = lib.literalExpression "<name>";
        description = ''
          The ProviderConfig's own `metadata.name` -- the exact string a managed resource's
          `spec.providerConfigRef.name` has to match. Defaults to this provider's attribute name,
          which is the only default in this module that cannot go wrong: it is derived from the
          declaration rather than guessed, and a consumer reading the attribute name off the same
          file gets the same answer.

          Set it explicitly when a ProviderConfig already exists in the cluster under a different
          name and this declaration is adopting it. Getting it wrong is quiet: the resource's
          `providerConfigRef` resolves to nothing, so it never reconciles at all -- no apply error,
          no status, just a CR that sits there looking applied.
        '';
      };

      providerConfigNamespace = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          Namespace for this provider's ProviderConfig object, or `null` (the default) for the
          cluster-scoped form.

          Crossplane v2 introduced namespaced variants of several types that used to exist only
          cluster-scoped. Getting the scope wrong is quiet in exactly the way that hurts: a managed
          resource's `providerConfigRef` resolves against the scope its own kind expects, finds
          nothing, and the resource never reconciles -- no error on apply, no status, just a CR that
          sits there. Leave this `null` unless the installed provider actually serves a namespaced
          ProviderConfig, and confirm which one it serves rather than inferring it from the
          Crossplane version.
        '';
      };

      providerConfigSpec = mkOption {
        type = types.attrs;
        default = { };
        example = lib.literalExpression ''{ projectID = "a-consumer-specific-identifier"; }'';
        description = ''
          Extra keys merged into this ProviderConfig's `spec`, for the scoping fields a particular
          provider requires beyond credentials -- a project identifier, an account, a default
          region.

          A deliberate hole in this module rather than a set of typed options, for two reasons.
          nixiac does not know any provider's ProviderConfig schema (see
          `providerConfigApiVersion`), so typing these would be re-deriving one provider's CRD one
          field at a time and would be wrong for the next one. And every value that belongs here is
          a CONSUMER value -- which project, which account -- which is exactly the class of fact this
          repo must never hold. The consumer that imports nixiac supplies them; nixiac renders them
          and keeps none.

          `spec.credentials` is rendered by this module and must not be set here.
        '';
      };

      credentialsSecret = mkOption {
        type = types.nullOr (types.submodule credentialsSecretModule);
        default = null;
        example = lib.literalExpression ''
          {
            name = "example-cloud-credentials";
            namespace = "crossplane-system";
            key = "credentials";
          }
        '';
        description = ''
          Where this provider's credentials live, as a name/namespace/key REFERENCE. Never a value:
          a public repo that could hold a credential eventually holds one, and a credential in a Nix
          store path is world-readable on every machine that evaluated it.

          Required. A ProviderConfig with no credentials is accepted by the API server and fails at
          RECONCILE time, in a controller log -- and the failure is not "provider down", it is
          "these resources are no longer being observed", which looks like nothing at all from
          outside. Declaring a provider without saying where its credentials come from is therefore
          a build-time error here: the one place the mistake is cheap.

          ⚠ nixiac renders `spec.credentials.source = "Secret"` only. Providers on some clouds can
          instead take an injected workload identity and need no Secret at all, which this option's
          shape cannot express -- an honest gap, tracked as `experiments/README.md` #001 rather
          than papered over with a nullable field that would also weaken the assertion above.
        '';
      };
    };
  };

  providersOption = mkOption {
    type = types.attrsOf (types.submodule providerModule);
    default = { };
    description = ''
      The providers this control plane installs, keyed by a short name that also becomes the
      default ProviderConfig name.

      Each entry is a package, a pinned version, the API group of that provider's own
      ProviderConfig kind, and a REFERENCE to where its credentials live. No entry ever holds a
      credential value, and no entry holds a consumer resource value -- provider-specific scoping
      fields go through `providerConfigSpec`, which this module renders and never fills.

      Keep this list as short as the consumer actually needs. Provider packaging for the large
      clouds is split into a family base package plus one package per service group precisely
      because CRD count is a real cost to the API server, and installing a service package "in
      case" is paying for it -- see `nixiac.activation` and `studies/crd-footprint.md`.
    '';
  };
in
{
  inherit credentialsSecretModule providerModule providersOption;
}
