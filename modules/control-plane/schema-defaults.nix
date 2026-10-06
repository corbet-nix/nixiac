# SPDX-License-Identifier: MIT OR Apache-2.0
# modules/control-plane/schema-defaults.nix
#
# The inverted-defaults third of ./schema.nix's option inventory, moved here verbatim: the
# `defaults.managementPolicies`, `defaults.deletionPolicy`, and
# `defaults.acknowledgeDangerousDefaults` options every managed resource inherits. No option
# was added, removed, renamed, retyped, or re-defaulted in the move. Imported by ./schema.nix,
# which splices the returned subtree into `options.nixiac` as `defaults`, in its original
# position (after `providers`, before `helmRelease`).

{
  lib,
  actions,
}:

let
  inherit (lib)
    mkOption
    types
    ;
in
{
  managementPolicies = mkOption {
    # DELIBERATELY `listOf str` rather than `listOf (enum actions.legal)`. An enum here would
    # reject an illegal member first, which makes the assertion below unreachable -- and the
    # assertion is the better guard, because it can consult lib/management-actions.nix's
    # `rejected` table and answer "you probably meant this instead" for the specific names that
    # get written by mistake. Two guards for one condition, one of them unreachable, is worse
    # than one guard with a message that teaches.
    type = types.listOf types.str;
    default = [ "Observe" ];
    example = [
      "Observe"
      "Create"
      "Update"
    ];
    description = ''
      The `spec.managementPolicies` every managed resource rendered through
      `lib.mkManagedResource` inherits unless it overrides them.

      THIS DEFAULT IS THE LOAD-BEARING CHOICE IN THE WHOLE MODULE. Crossplane's own default is
      `[ "*" ]` -- every action, including Update and Delete -- and it is the right default for
      a control plane that CREATES what it manages. It is exactly backwards for adopting
      resources that already exist and are already in production, and the failure is silent:
      Crossplane treats `spec.forProvider` as the source of truth, so on the FIRST reconcile of
      a freshly-applied CR it converges the LIVE resource to whatever the spec says. The spec of
      a just-written adoption manifest is, by construction, a partial hand-transcription of
      what the live resource looks like. Reading crossplane-runtime's own reconciler settles the
      timing: when the observation is not up to date, the diff is logged at DEBUG level and
      `external.Update()` is called in the SAME pass. No confirmation step, no
      drift-detected condition to notice first.

      `[ "Observe" ]` inverts it: the resource is read, `status.atProvider` is populated, and
      nothing is ever written. The dangerous behaviour is then something a specific resource
      asks for, with a written reason, rather than something every resource has by default and
      only the careful ones remove.

      ⚠ `[ "Observe" ]` does not prove an adoption is CORRECT. An observe-only resource whose
      spec is wildly wrong still reports `Synced=True`: when the policy forbids Update, the
      diff is logged at DEBUG and the reconcile is marked successful. `Synced` means "the
      controller ran", not "the declaration matches reality".

      ⚠ Do not reach for `LateInitialize` to close that gap. It answers "does my spec match
      reality?" by rewriting the spec to match reality -- which is why it is in the
      intent-required set alongside Delete despite touching nothing in the cloud.
    '';
  };

  deletionPolicy = mkOption {
    type = types.enum actions.legalDeletionPolicies;
    default = "Orphan";
    description = ''
      The `spec.deletionPolicy` every CLUSTER-SCOPED managed resource rendered through
      `lib.mkManagedResource` inherits unless it overrides it. Crossplane's own default is
      `Delete`; nixiac's is `Orphan`.

      What `Delete` breaks: it decides what happens to a real cloud resource when its
      DECLARATION goes away -- and declarations go away for reasons with nothing to do with
      intent. A rename. A refactor. A file moved between directories. A GitOps prune of a path
      that stopped being rendered. Under `Delete` each of those destroys production
      infrastructure; under `Orphan` each of them is a no-op that leaves the resource running
      and unmanaged, which is recoverable in an afternoon.

      ⚠ This field only exists on the legacy, cluster-scoped managed-resource kinds. The modern
      v2 namespaced kinds have no `deletionPolicy` at all, and `lib.mkManagedResource` therefore
      omits it for them -- which loses nothing, because on a modern kind orphan-on-delete comes
      from the ABSENCE of `Delete` in `managementPolicies`, which the default above already
      gives. Asking for `Delete` on a namespaced resource is a hard error rather than a silent
      omission, so that nobody believes a request took effect that never reached the cluster.
    '';
  };

  acknowledgeDangerousDefaults = mkOption {
    type = types.nullOr types.str;
    default = null;
    example = "This control plane owns the lifecycle of every resource it renders; nothing here pre-existed it.";
    description = ''
      A written reason for turning off the safe defaults above. Required as soon as
      `deletionPolicy = "Delete"`, or `managementPolicies` contains anything other than
      `Observe`.

      A SENTENCE, not a boolean, and that is the entire mechanism. `= true` can be typed by
      reflex, reads as noise in a diff, and answers no question a year later. A sentence has to
      be composed, it shows up in review as prose someone chose to write, it names the person
      who accepted the risk by being in their commit, and it is still legible to whoever
      inherits the declaration. An empty or whitespace-only string does not count -- the
      assertion checks for content, not for presence.

      This gates the global DEFAULT. A single resource that needs converging or destroying
      asks for it per resource, through `lib.mkManagedResource`'s own `acknowledgeDangerous`,
      which is the narrower and better place for it: this option makes every resource dangerous
      at once.
    '';
  };
}
