# Threat Model — azure-secure-webapp

Scope: pipeline identities, the Terraform state plane, and the reusable-workflow supply chain.
This document states controls, **accepted risks**, and deferred work. Every Checkov suppression
maps to a row here or in `checkov-decisions.md`.

## 1. Assets

| Asset | Sensitivity | Authorised access |
|---|---|---|
| Terraform state (per-env containers) | **High** — contains secrets in plaintext | that env's deploy identity (write); plan identity (read) |
| Workload resource groups | Medium | that env's deploy identity |
| CI identities + federated credentials | **High** | `bootstrap-ci`, applied manually by a human |
| Reusable workflows (`cicd-platform`) | **High** — blast radius across consumers | platform maintainers via PR |

## 2. Identity design

| Identity | Subject | Roles |
|---|---|---|
| `id-gha-portal-plan` | `repo:…@<ownerId>/…@<repoId>:pull_request` | Reader (sub); App Service auth-settings list action (dev RG); Storage Blob Data Reader (state containers) |
| `id-gha-portal-<env>` | `repo:…@<ownerId>/…@<repoId>:environment:<env>` | Contributor + RBAC Administrator on own RG; Storage Blob Data Contributor on own container; Reader (sub) |

Approval is enforced by **Entra**: GitHub mints an `environment:<env>` subject only for a job
that passed that environment's protection rules, and the credential accepts only that subject.
A malicious YAML edit cannot forge the subject.

### Immutable subjects
GitHub embeds the immutable owner-ID and repo-ID in `sub`. We trust that exact form.
Name-only subjects are rejected by design: they are vulnerable to repo rename/transfer
squatting, where a re-created old name would silently inherit trust.

## 3. Controls enforced

- OIDC only; no long-lived client secrets or certificates in GitHub.
- Read-only identity for PR plans (`plan` can execute code via providers/data sources).
- Write access scoped to one resource group + one state container per environment.
- Remote state with blob lease lock; `concurrency` group serialises applies per environment.
- Plans use `-lock=false` because a reader cannot acquire the lease.
- Callers pinned to platform release tags; actions pinned to commit SHAs; Dependabot proposes, a human reviews.
- Caller sets the `permissions` ceiling; no `secrets: inherit`.
- Inputs passed via `env:`, never `${{ }}` inside `run:` (script-injection safe).
- SQL Entra admin is an explicit variable, never `azurerm_client_config.current`.
- Resource groups owned by `bootstrap-ci` and read as data sources, so `destroy` cannot delete the scope holding role assignments.
- Static tags only (`env`, `managed-by`, `owner`); no per-run tag, which would cause perpetual drift.

## 4. Accepted risks (known limits)

| # | Limit | Why accepted now | Production change |
|---|---|---|---|
| 1 | **RBAC Administrator at resource-group scope is unconstrained.** The deploy identity can assign itself `Owner` on its own RG, and grant any role there to any principal. | Contained to a single environment RG; required because the stack creates role assignments (app identity → Key Vault Secrets User). `Contributor` alone cannot create role assignments. | ABAC condition restricting which role definitions may be assigned (`roleAssignmentCondition`), and split role-assignment authority from deployment authority. |
| 2 | **Subscription-wide `Reader` exposes other environments' metadata.** Each identity can enumerate resource names, types and configuration in `stage`/`prod`. Names and settings, not secret values. | Needed for provider/data-source reads; low impact, no data-plane access to other envs. | Scope `Reader` to the environment's own resource group; grant extra read scopes only where a data source genuinely requires it. |
| 3 | **Apply re-plans, so the applied plan can differ from the reviewed plan.** If `main` moves between review and approval, the apply job computes a fresh plan. | Plans and state contain secrets, and this is a **public** repo — artifacts are world-readable, so `tfplan` is never uploaded. | Private repo + encrypted plan artifact passed from the reviewed plan to apply; or apply gated on the reviewed commit SHA with a drift check. |
| 4 | **The state storage account is publicly reachable.** Required for laptop access and GitHub-hosted runners. | Entra-only auth (`shared_access_key_enabled = false`), private containers, per-container RBAC. Network reachability ≠ authorisation. | Self-hosted runner inside the VNet + private endpoint for blob; disable public network access. |
| 5 | Plan identity can read `stage`/`prod` state containers. | One plan identity serves all envs; only same-repo PRs match the subject (fork PRs present a different subject and are rejected). | Scope plan blob-read to `dev` only, or one plan identity per environment. |
| 6 | Solo reviewer can approve their own deployment. | Single-account learning environment. | Enable "prevent self-review"; require a second approver for `prod`. |
| 7 | Hosted runners cannot reach private data planes. Key Vault/SQL have public access disabled, so control-plane changes work but data-plane operations (e.g. `azurerm_key_vault_secret`) return 403. | Secret **values** are deliberately not managed in Terraform. | Self-hosted runner in the VNet. |

## 5. Deferred (tracked, not forgotten)

- SQL auditing to Log Analytics + vulnerability assessment → M6 / Defender work.
- Blob-read auditing on state containers → M6. This matters: it tells you **who read your state**.
- Customer-managed keys for regulated data.
- Zone redundancy and non-Basic SKUs for production (guard already enforced by `precondition`).

## 6. Incident log

| Symptom | Root cause | Fix |
|---|---|---|
| `AADSTS700213: No matching federated identity record … subject 'repo:owner@id/repo@id:pull_request'` | Credentials trusted the name-only subject; GitHub presents immutable owner-ID/repo-ID | Updated all four federated subjects to the immutable form (in-place update, 4 changed) |
| `could not configure AzureCli Authorizer … Please run 'az login'` | An OIDC prerequisite was absent, so the backend fell through its auth chain to Azure CLI. Variables had been created at **environment** scope, invisible to jobs without an environment | Moved identity IDs to **repository** variables; secrets that `plan.yml` forwards must also be repository-level |
| Plan showed the SQL Entra admin as the current client | Admin `object_id` came from `azurerm_client_config.current`, which in CI resolves to the **pipeline identity** — privilege escalation and admin lockout | Admin login and object ID are explicit variables |
| `reference to undeclared resource` after refactor | Non-idempotent find/replace produced `data.data.azurerm_resource_group.main` | Anchored the replacement; `terraform validate` in CI catches this class |

## 7. Why a shared identity across environments is worse

One identity trusted by every environment means a single stolen or mis-scoped token reaches
dev, stage and prod state and resources at once. Per-environment subjects plus per-resource-group
and per-container RBAC contain the blast radius to one environment, and make the environment
approval gate meaningful.