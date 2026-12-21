# nixiac

`nixiac` is the declarative model of a [Crossplane](https://crossplane.io)
control plane: which control plane runs, at which pinned version, with which
providers, each wired to a credential **reference**, and how much API-server
memory its CRD footprint may cost. It renders plain Kubernetes objects as Nix
data. It installs nothing, applies nothing, and reaches no cluster.

It is one of the nix\* family repos, each of which owns one concern of a
NixOS fleet. nixiac owns the Crossplane control-plane concern and sits beside
the repos that own the cluster and the workloads; it depends on none of them.

The output is `nixiac.manifests`: an attribute set of Kubernetes objects that
any GitOps renderer, client, or reader can consume. nixiac also inverts
Crossplane's two dangerous defaults, so converging or destroying a resource
that already exists has to be asked for, per resource, in writing.

## Flake outputs

`flake.nix` defines the following outputs for `x86_64-linux` and
`aarch64-linux`:

| Output | Contents |
|---|---|
| `nixosModules.controlPlane`, `nixosModules.activation`, `nixosModules.manifests` | The three module files. |
| `nixosModules.default` | `controlPlane` + `activation`. |
| `modules.controlPlane`, `modules.activation`, `modules.manifests`, `modules.default` | The same modules under a name that does not claim a host. |
| `lib.mkManagedResource` | The Nix → Crossplane managed-resource rendering function. |
| `lib.mkResourceLedger` | The pure-Nix resource ledger synthesizer, validator, and Markdown renderer. |
| `lib.managementActions` | The management-action vocabulary as pure data. |
| `checks.<system>.eval-tests`, `checks.<system>.modules-evaluate`, `checks.<system>.leak-check` | The check outputs described under [Checks and tests](#checks-and-tests). |
| `formatter.<system>` | `nixfmt-rfc-style`. |

There are no `packages`, `homeManagerModules`, or `systemManagerModules`
outputs.

## Usage

```nix
# consumer flake.nix
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  inputs.nixiac.url = "git+https://git.corbet.ch/corbet-nix/nixiac.git?allRefs=1";

  outputs = { self, nixpkgs, nixiac, ... }: {
    nixosConfigurations.host-a = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        nixiac.nixosModules.default # controlPlane + activation
        ./control-plane.nix
      ];
    };
  };
}
```

```nix
# control-plane.nix -- placeholders only
{ ... }:
{
  nixiac = {
    enable = true;
    controlPlane = "crossplane";
    version = "v2.3.4";

    providers.example-cloud = {
      package = "xpkg.crossplane.io/example-org/provider-family-example-cloud";
      version = "v2.6.0";

      # Read this off the installed provider; it cannot be derived.
      #   kubectl get crd -o name | grep providerconfig
      providerConfigApiVersion = "example-cloud.crossplane.io/v1beta1";

      # Consumer-specific scoping. nixiac renders it and keeps none of it.
      providerConfigSpec.projectID = "a-consumer-specific-identifier";

      # A reference, never a value.
      credentialsSecret = {
        name = "example-cloud-credentials";
        namespace = "crossplane-system";
        key = "credentials";
      };
    };

    defaults = {
      managementPolicies = [ "Observe" ];
      deletionPolicy = "Orphan";
    };

    activation = {
      enable = true;
      activate = [ "examples.example-cloud.crossplane.io" ];
    };
  };
}
```

Rendering one adopted resource:

```nix
let
  lib = nixpkgs.lib;
  adopted = nixiac.lib.mkManagedResource {
    inherit lib;
    apiVersion = "example.example-cloud.crossplane.io/v1beta1";
    kind = "Example";
    name = "an-example";
    namespace = "example";
    externalName = "the-identifier-the-cloud-already-uses";
    providerConfigRef = "example-cloud";
    forProvider = { region = "somewhere"; };
    # managementPolicies defaults to [ "Observe" ]; deletionPolicy to "Orphan".
    # Anything else requires acknowledgeDangerous = "a sentence".
  };
in
builtins.toJSON adopted
```

Handing the whole output to a renderer:

```nix
map builtins.toJSON (lib.attrValues config.nixiac.manifests)
```

JSON is a subset of YAML 1.2, so no YAML tool is needed between the
declaration and the object.

## Rendered objects

The modules write these keys into `nixiac.manifests`:

| Key | Object |
|---|---|
| `provider-<name>` | `pkg.crossplane.io/v1` `Provider`; `spec.package` is `<package>:<version>`. |
| `providerconfig-<name>` | A `ProviderConfig` using the declared `providerConfigApiVersion`; `spec.credentials.source` is `"Secret"` and `spec.credentials.secretRef` is the declared name/namespace/key reference. |
| `activationpolicy-<policyName>` | `ManagedResourceActivationPolicy` with `spec.activate`, rendered only when `nixiac.activation.enable` is true. |

`nixiac.helmRelease` is published whether or not `enable` is set. It contains
`chart = "crossplane"`, `repository = nixiac.chartRepository`,
`version = nixiac.chartVersion` (or `nixiac.version` when that is `null`),
`namespace = nixiac.namespace`, and `values`. When
`nixiac.activation.enable` is true, `values` contains
`provider.defaultActivations = [ ]` so the chart's own permissive activation
policy is disabled.

## Options reference

### `nixiac.*`

Declared in `modules/control-plane/schema.nix`,
`modules/control-plane/schema-providers.nix`, and
`modules/control-plane/schema-defaults.nix`.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixiac.enable` | `bool` | `false` | Render this control plane's objects into `nixiac.manifests`; does not gate validation. |
| `nixiac.controlPlane` | `enum [ "crossplane" ]` | `"crossplane"` | Which control plane is declared; one member today. |
| `nixiac.version` | `nullOr str` | `null` | Pinned control-plane release; must be a concrete version. |
| `nixiac.chartVersion` | `nullOr str` | `null` | Chart version when it differs from `version`; `null` means `version`. |
| `nixiac.chartRepository` | `str` | `"https://charts.crossplane.io/stable"` | Helm repository published for the installer. |
| `nixiac.namespace` | `str` | `"crossplane-system"` | Namespace the control plane runs in. |
| `nixiac.providers` | `attrsOf (submodule …)` | `{ }` | Provider table, keyed by a short name. |
| `nixiac.defaults.managementPolicies` | `listOf str` | `[ "Observe" ]` | Management actions every rendered resource inherits. |
| `nixiac.defaults.deletionPolicy` | `enum [ "Orphan" "Delete" ]` | `"Orphan"` | Deletion policy every cluster-scoped rendered resource inherits. |
| `nixiac.defaults.acknowledgeDangerousDefaults` | `nullOr str` | `null` | Written reason required to change either default above. |
| `nixiac.helmRelease` | `attrs` (`readOnly`) | assigned, no default | Derived installer facts: `chart`, `repository`, `version`, `namespace`, `values`. |

### `nixiac.providers.<name>.*`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixiac.providers.<name>.package` | `nullOr str` | `null` | Package reference without a tag or digest. |
| `nixiac.providers.<name>.version` | `nullOr str` | `null` | Exact provider release, joined as `package:version`. |
| `nixiac.providers.<name>.providerConfigApiVersion` | `nullOr str` | `null` | `group/version` of the provider's own ProviderConfig kind. |
| `nixiac.providers.<name>.providerConfigName` | `str` | the attribute name | `metadata.name` of the ProviderConfig. |
| `nixiac.providers.<name>.providerConfigNamespace` | `nullOr str` | `null` | Namespace for a namespaced ProviderConfig; `null` means cluster-scoped. |
| `nixiac.providers.<name>.providerConfigSpec` | `attrs` | `{ }` | Extra `spec` keys for provider-specific scoping; must not contain `credentials`. |
| `nixiac.providers.<name>.credentialsSecret` | `nullOr (submodule …)` | `null` | Credential reference; required on a declared provider. |
| `nixiac.providers.<name>.credentialsSecret.name` | `nullOr str` | `null` | Secret name. |
| `nixiac.providers.<name>.credentialsSecret.namespace` | `nullOr str` | `null` | Secret namespace. |
| `nixiac.providers.<name>.credentialsSecret.key` | `nullOr str` | `null` | Key inside the Secret. |

### `nixiac.activation.*`

Declared in `modules/activation.nix`.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixiac.activation.enable` | `bool` | `false` | Render the activation policy and set the Helm values that make it take effect. |
| `nixiac.activation.policyName` | `str` | `"nixiac"` | `metadata.name` of the rendered policy. |
| `nixiac.activation.apiVersion` | `str` | `"apiextensions.crossplane.io/v1alpha1"` | API group/version of the activation-policy kind. |
| `nixiac.activation.activate` | `listOf str` | `[ ]` | Resource types allowed to materialise real CRDs. |
| `nixiac.activation.acknowledgeWildcardActivation` | `nullOr str` | `null` | Written reason required for `[ "*" ]`. |

### `nixiac.manifests`

Declared in `modules/manifests.nix`.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixiac.manifests` | `attrsOf attrs` | `{ }` | Output attrset of Kubernetes objects, keyed by a short name; writable so a consumer can add objects. |

### `lib.mkManagedResource` arguments

`lib.mkManagedResource` is a plain function, not a module. Its arguments are:

| Argument | Shape | Default | Notes |
|---|---|---|---|
| `lib` | attribute set | required | Supplies `lib.optionalAttrs`, `lib.elem`, and the other helpers used by the function. |
| `apiVersion` | string | required | Must be non-blank. |
| `kind` | string | required | Must be non-blank. |
| `name` | string | required | Becomes `metadata.name`; must be non-blank. |
| `scope` | `"namespaced"` or `"cluster"` | `"namespaced"` | Selects the modern or legacy managed-resource generation. |
| `namespace` | string or `null` | `null` | Required for `scope = "namespaced"`; must be `null` for `scope = "cluster"`. |
| `externalName` | string or `null` | `null` | Required and non-blank; rendered as `metadata.annotations."crossplane.io/external-name"`. |
| `forProvider` | attribute set | `{ }` | Rendered under `spec.forProvider` unchanged. |
| `initProvider` | attribute set or `null` | `null` | Rendered under `spec.initProvider` only when given. |
| `providerConfigRef` | string or `null` | `null` | Rendered as `spec.providerConfigRef.name` only when given. |
| `managementPolicies` | list of strings | `[ "Observe" ]` | Must be non-empty and may contain only `Observe`, `Create`, `Update`, `Delete`, `LateInitialize`, `*`. |
| `deletionPolicy` | string | `"Orphan"` | Must be `Orphan` or `Delete`; rendered only for `scope = "cluster"`. |
| `acknowledgeDangerous` | string or `null` | `null` | Required when `managementPolicies` contains anything but `Observe`, or when `deletionPolicy = "Delete"`. |
| `labels` | attribute set | `{ }` | Rendered under `metadata.labels` when non-empty. |
| `annotations` | attribute set | `{ }` | Merged into `metadata.annotations`. |

### `lib.managementActions`

Pure data with these fields:

| Field | Contents |
|---|---|
| `legal` | `[ "Observe" "Create" "Update" "Delete" "LateInitialize" "*" ]` |
| `safe` | `[ "Observe" ]` |
| `intentRequired` | `[ "Create" "Update" "Delete" "LateInitialize" "*" ]` |
| `legalDeletionPolicies` | `[ "Orphan" "Delete" ]` |
| `rejected` | Names such as `Orphan`, `MustCreate`, and `FullControl`, each with the text to write instead. |

### `lib.mkResourceLedger` arguments

`lib.mkResourceLedger` is a pure function over `lib` and plain data (no `pkgs`, no derivations). It synthesizes `s3-bucket` and `s3-store` rows from `s3Stores`, validates all rows against declared kinds/states/holders and S3 catalog parity, and returns `{ rows, errors, markdown }`.

```nix
let
  ledger = nixiac.lib.mkResourceLedger {
    inherit lib;
    resources = builtins.fromTOML (builtins.readFile ./resources.toml);
    s3Stores = {
      store-a = {
        key.scope = "store-wide";
        buckets = [
          { name = "bucket-free"; purpose = "spare bucket"; }
        ];
        ledger = {
          plan = "plan-a";
          limits = "100 GB";
          cost = "0 EUR";
          evidence = "console";
          buckets.bucket-free = {
            holder = "free";
            state = "free";
            since = "2026-01-01";
            notes = "ready";
            content = "empty";
          };
        };
      };
    };
  };
in
ledger.markdown
```

| Argument | Shape | Default | Notes |
|---|---|---|---|
| `lib` | attribute set | required | Supplies `nixpkgs.lib` helpers used by the function. |
| `resources` | attribute set | required | Typically from `builtins.fromTOML`; optional keys `kinds`, `states`, `projects`, and `resource` (all default to `[ ]`). |
| `s3Stores` | attribute set | `{ }` | Keyed by store name; each entry has optional `buckets`, optional `key.scope`, and `ledger` (missing `ledger` is reported in `errors`). |
| `ownerHolder` | string | `"infra"` | Reserved holder name for owner-operated resources. |
| `ownerHolderDescription` | string | `"the fleet's own use"` | Description printed for `ownerHolder` in the Markdown `Holders:` footer. |
| `gatewayLabel` | string | `"self-hosted gateway"` | Label used on `newBucket` gateway lines under `Free today:`. |
| `title` | string | `"Resource ledger"` | Top-level `#` heading of the rendered Markdown. |
| `generatedComment` | string or `null` | `null` | When non-null, rendered as `<!-- ... -->` between the title and intro with single blank lines. |
| `intro` | string | ``Resources are lent to projects and return as `free` when no longer held.`` | Intro text placed between the title (or comment) and `## Spare S3 right now`. |

## The inverted defaults

Crossplane's own defaults are `managementPolicies: ["*"]` (every action,
including Update and Delete) and `deletionPolicy: Delete` (removing the CR
destroys the real resource). Both are appropriate when the control plane
created what it manages, and both are wrong when adopting resources that
already exist and are already in production.

nixiac's defaults are `[ "Observe" ]` and `"Orphan"`. Reaching any other
action, or `Delete`, requires a written, non-blank reason:

- at module level, `nixiac.defaults.acknowledgeDangerousDefaults` unlocks the
  global default;
- per resource, `lib.mkManagedResource`'s `acknowledgeDangerous` unlocks that
  one object.

`Observe` is the only action that needs no reason, because it is the only one
that cannot change or destroy an existing resource. `LateInitialize` is gated
with the rest: it changes nothing in the cloud, but it rewrites the declared
spec to match reality and so removes the evidence an adoption check depends
on.

On a `scope = "namespaced"` resource, `deletionPolicy` is not rendered at
all, because the modern v2 kinds have no such field. Orphan-on-delete there
comes from the absence of `Delete` in `managementPolicies`. Asking for
`deletionPolicy = "Delete"` on a namespaced resource is an error rather than a
silent omission.

## What fails at evaluation

| Refused | Because |
|---|---|
| `nixiac.version` unset or not a concrete three-component release (`latest`, `stable`, a branch, a bare major, or `major.minor`) | An unpinned control plane upgrades itself between reconciles under live resources. |
| `nixiac.chartVersion` not pinned, when set | A moving chart version installs a moving application version. |
| `nixiac.controlPlane` set to anything but `"crossplane"` | The enum has one member and there is no renderer for another. |
| A provider with `package` unset | A `Provider` object with nothing to install applies cleanly and does nothing. |
| A provider whose `version` is unset or not pinned | An unpinned provider is replaced under a running control plane. |
| Two providers declaring the same `package` | Two `Provider` objects race to install the same controller. |
| A `package` carrying its own `:tag` or `@digest` | The version belongs in `version`; two copies can drift. |
| A missing or malformed `providerConfigApiVersion` (not `group/version`) | A guessed ProviderConfig group renders an object the API server rejects as an unknown kind. |
| A provider with no `credentialsSecret` | A ProviderConfig with no credentials fails at reconcile time, in a controller log. |
| An incomplete `credentialsSecret` (blank name, namespace, or key) | A partial reference renders something that looks wired up and resolves to nothing. |
| `providerConfigSpec.credentials` set | nixiac renders `credentials` from `credentialsSecret`; two definitions would collide. |
| `nixiac.defaults.managementPolicies` empty | Not even `Observe` applies, so the resource reads nothing. |
| An illegal management action (`Orphan`, `MustCreate`, `FullControl`, `Ignore`, or any unknown name) | The API server rejects it at apply time; the `rejected` table says what to write instead. |
| Any action other than `Observe` in the defaults without `acknowledgeDangerousDefaults` | See [The inverted defaults](#the-inverted-defaults). |
| `defaults.deletionPolicy = "Delete"` without `acknowledgeDangerousDefaults` | Removing a declaration would destroy the real resource. |
| `nixiac.activation.enable = true` with an empty `activate` | With the chart's permissive policy disabled, no type gets a CRD. |
| An empty or whitespace-only `activate` entry | It matches no type and reads as an activated type. |
| `activate = [ "*" ]` without `acknowledgeWildcardActivation` | It reproduces the full CRD footprint the mechanism exists to avoid. |
| An object in `nixiac.manifests` lacking `apiVersion`, `kind`, or `metadata.name` | It renders and syncs cleanly, then fails in a controller log. |
| `lib.mkManagedResource`: blank `apiVersion`, `kind`, `name`, or `externalName`; an invalid `scope`; a namespaced resource without a namespace; a cluster-scoped resource with one | Shape checks that make the object addressable and correctly placed. |
| `lib.mkManagedResource`: an illegal or empty `managementPolicies`; a dangerous action or `deletionPolicy = "Delete"` without `acknowledgeDangerous`; `deletionPolicy = "Delete"` on a namespaced resource | The vocabulary and intent gates described above. |

Validation is not gated on `enable`: a declared provider, or a declared
activation list, is checked whether or not its module renders anything.

## Checks and tests

`nix flake check` evaluates the `checks` output for both supported systems.
The outputs are:

| Check | What it verifies |
|---|---|
| `checks.<system>.eval-tests` | Runs 68 control-plane checks, 21 activation checks, 45 managed-resource checks, and 19 resource-ledger checks, each assertion in both directions, plus the results of three `nixtest.lib.mkPurityChecks` calls (one each for `control-plane`, `activation`, and `manifests`). Any failed check throws a report naming each failure; otherwise it writes a marker file. |
| `checks.<system>.modules-evaluate` | Evaluates a `lib.nixosSystem` that composes `controlPlane`, `activation`, and `examples/control-plane/configuration.nix`, and writes the toplevel derivation path after discarding its string context. It evaluates the system and does not build it. |
| `checks.<system>.leak-check` | Runs `nixtest.lib.mkLeakCheck` over `self`, scanning the published source for the family's known private patterns. |

The purity checks compose each module file **alone** against a shared bare
stub and compare the result against the same stub without the module, so the
claim that these modules touch no host-only surface is proven per file rather
than for the group as a whole. Each purity check also carries a decoy that
does bind `pkgs`, add a systemd unit, and install a package, so the
comparison is shown capable of failing.

Nothing in the check suite builds or boots a machine: the modules render
plain data, and validation and rendering are properties of an evaluation.
`modules-evaluate` also does not build the composed system.

CI is configured through `.ci/ccid.toml` and `.ci/jobs.json`. The `verify` job
runs `bash .ci/run-cached.sh` on the Forgejo `linux` runner with the `native`
and `list` check selections; `native` builds the checks for the native
system. The `eval` selection evaluates every declared system without building
it.

## Integration with sibling nix\* repos

- **Inputs:** the only non-nixpkgs input is `nixtest`
  (`git+https://git.corbet.ch/corbet-nix/nixtest-corbet-ch.git`), a lib-only
  test fixture used for `mkPurityChecks`, `mkLeakCheck`, and their shared
  conventions. It is not composed into any exported module.
- **Reverse dependencies:** no sibling nix\* repository's `flake.nix` lists
  nixiac as an input.
- **No product inputs:** nixiac deliberately takes no input on another
  product repo in the family. A control plane is composed alongside the
  cluster and the workloads, not on top of them. Where a sibling's option is
  consulted, it is read defensively (`config.<sibling>.<option> or <default>`),
  so the module still evaluates when that sibling is absent. The same pattern
  is used in-repo for `config.nixiac.activation.enable or false`.
- **Shape:** the duplicate-package check and its `deepSeq` forcing note follow
  the same pattern as nixstorage's disk table; nixiac assumes a Kubernetes API
  server exists (for example one declared by nixk3s) and has no opinion on how
  it got there.

## Repository layout

| Path | Contents |
|---|---|
| `flake.nix` | Outputs listed under [Flake outputs](#flake-outputs). |
| `modules/control-plane.nix` | Entry point importing `schema.nix`, `validation.nix`, and `render.nix`. |
| `modules/control-plane/schema.nix` | Control-plane, version, chart, namespace, provider, defaults, and `helmRelease` options. |
| `modules/control-plane/schema-providers.nix` | The provider submodule and `credentialsSecret` submodule. |
| `modules/control-plane/schema-defaults.nix` | `defaults.managementPolicies`, `defaults.deletionPolicy`, and `defaults.acknowledgeDangerousDefaults`. |
| `modules/control-plane/validation.nix` | Eval-time assertions for the control-plane and provider options. |
| `modules/control-plane/render.nix` | `helmRelease` derivation and the rendered `Provider` / `ProviderConfig` objects. |
| `modules/activation.nix` | CRD footprint budget options, assertions, and the activation-policy object. |
| `modules/manifests.nix` | The `nixiac.manifests` output option and its addressability assertion. |
| `lib/managed-resource.nix` | `mkManagedResource`, with the inverted defaults and its own `throw`-based guards. |
| `lib/resource-ledger.nix` | `mkResourceLedger`, the pure-Nix resource ledger validator and Markdown renderer. |
| `lib/management-actions.nix` | The management-action vocabulary table. |
| `examples/control-plane/configuration.nix` | Composed example used by the `modules-evaluate` check. |
| `checks/` | The eval-time check groups, purity checks, leak check, and composed-example evaluation. |
| `docs/design.md` | Reasoning stated as decisions. |
| `experiments/README.md` | Open questions tracked as experiments. |
| `studies/` | Written-up findings, including the CRD-footprint and management-policy surveys. |
| `.ci/` | CI selection and the cached runner. |
| `LICENSE-MIT`, `LICENSE-APACHE` | The two outbound licence texts. |

## Status

Pre-alpha. The three modules and all three lib exports are implemented: schema,
eval-time assertions, and plain-data rendering, with 153 explicitly listed
check results covering the assertions in both directions, plus three purity
checks and the composed-example evaluation.

What has not happened yet:

- No manifest this repo rendered has been applied to a real cluster. Claims
  about what the API server accepts come from upstream source, upstream
  documentation, or surveys, not from this repo having run.
- `spec.initProvider` on an adopted resource is unverified. It is the only
  `ignore_changes` analogue available, but its documentation describes a merge
  "when the resource is created", and a resource nixiac adopts is never
  created by Crossplane. `mkManagedResource` renders the field as given. See
  `experiments/README.md` #002.
- Credentials are Secret-sourced only. A provider that takes an injected
  workload identity and needs no Secret cannot be expressed. See
  `experiments/README.md` #001.
- The activation mechanism is alpha upstream, and its API group is expected to
  move. `nixiac.activation.apiVersion` exists so a consumer can correct it in
  one place. See `experiments/README.md` #003 and #004.

- [x] `nixosModules.controlPlane`
- [x] `nixosModules.activation`
- [x] `nixosModules.manifests`
- [x] `lib.mkManagedResource`
- [x] `lib.mkResourceLedger`
- [x] `lib.managementActions`
- [ ] a rendered manifest applied to a real cluster
- [ ] `initProvider` on an adopted resource, measured either way

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
