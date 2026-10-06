# SPDX-License-Identifier: MIT OR Apache-2.0
# modules/control-plane.nix
#
# WHICH CONTROL PLANE RUNS, AT WHICH PINNED VERSION, WITH WHICH PROVIDERS, WIRED TO WHICH
# CREDENTIALS BY REFERENCE -- and the two inverted defaults every managed resource this consumer
# renders inherits. Schema, eval-time assertion, and plain-data output only: there is no systemd
# unit here, nothing that reaches a cluster, and nothing that holds a credential value.
#
# A front door only: the sections the previous single-file revision carried now live in
# ./control-plane/schema.nix (option declarations), ./control-plane/validation.nix (assertions),
# and ./control-plane/render.nix (helmRelease facts and manifest joins). This path is unchanged,
# so `nixosModules.controlPlane`, `modules.controlPlane`, and the `mkPurityChecks` call in
# checks/default.nix that composes this module ALONE keep meaning the same composition.
#
# ── WHY A CONTROL PLANE IS A THING WORTH DECLARING IN NIX AT ALL ────────────────────────────────
#
# Not for Nix's sake. The motivation is that a control plane's own composition -- which providers
# exist, at which versions, pointed at which credentials -- is the one part of an
# infrastructure-as-code layer that is pure configuration and yet routinely ends up expressed as a
# general-purpose program: a TypeScript file, a Go module, a Helm values file three levels of
# templating deep. A program is opaque to anything that reads SOURCE rather than running it, which
# means the cloud layer becomes the one part of a setup that a documentation renderer, an
# architecture graph, or an audit cannot see.
#
# The exchange rate is measured, and it is not close: a full host evaluation costs ~95 s and throws
# every comment away; importing a plain-data .nix file costs ~0.021 s and keeps the prose. Three
# orders of magnitude, for the same fact. So this module publishes facts, and refuses to publish
# mechanism -- see `modules/manifests.nix` for what "publishes facts" means concretely, and
# `checks/default.nix`'s `nixtest.lib.mkPurityChecks` calls for that claim being proven rather
# than asserted.
#
# ── WHAT THIS MODULE DOES NOT OWN, STATED BEFORE WHAT IT DOES ──────────────────────────────────
#
#   NOT the cluster. Whatever runs a Kubernetes API server owns that; this module assumes one
#   exists and renders objects for it.
#   NOT the workloads. A control plane is not an application platform.
#   NOT credential VALUES, ever. `credentialsSecret` is a name/namespace/key triple -- a
#   REFERENCE. A public repo that could hold a credential would eventually hold one.
#   NOT per-consumer resource values. A project identifier, a region, an account -- those live in the
#   private consumer that imports this module, reachable through `providerConfigSpec` below, which
#   is a hole this module never fills.
{ ... }:
{
  imports = [
    ./manifests.nix
    ./control-plane/schema.nix
    ./control-plane/validation.nix
    ./control-plane/render.nix
  ];
}
