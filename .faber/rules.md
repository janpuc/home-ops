# Faber Learned Rules

<!-- Managed by Faber active learning. Edit freely, Faber deduplicates against existing bullets. -->

- When a cnpg-system (or other operator-namespace) Kustomization reports Reconciling/HealthCheckCanceled alongside FailedScheduling + descheduler eviction events, treat it as transient self-healing churn and do not edit manifests. Only escalate if it persists beyond one retryInterv (source: run_suggested_rule, policy flux-failure-fixer, run cab2fc3f-268)
- When a Flux Kustomization reports Ready=False with reason HealthCheckCanceled (or a dependent reports DependencyNotReady), classify as transient and take no action if: the Kustomization's status.lastAppliedRevision equals the GitRepository's latest revision, any dependsOn depende (source: run_suggested_rule, policy flux-failure-fixer, run aa01fdd0-8d4)
- When diagnosing a HelmRelease Ready=False, first check k8s_list helmreleases in the namespace: if the HelmRelease is absent and events show `UninstallSucceeded` plus a Kustomization prune of the owning path, classify as intentional decommission (noop/notify) instead of a manifest (source: run_suggested_rule, policy flux-failure-fixer, run f8c8f310-203)
