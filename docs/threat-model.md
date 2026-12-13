# Threat Model — Corporate CI/CD Centre (azure-secure-webapp)

Scope: the pipeline identities, the Terraform state plane, and the reusable-workflow
supply chain. This document states controls, accepted risks, and deferred work.
It is a living document; every suppression in Checkov maps to a row here.

## 1. Assets and trust boundaries

| Asset | Sensitivity | Who may touch it |
|---|---|---|
| Terraform state (per-env containers) | High (contains secrets) | deploy identity of that env only (write); plan identity (read) |
| Workload resource groups | Medium | deploy identity of that env only |
| CI identities / federated credentials | High | bootstrap-ci, run manually by a human |
| Reusable workflows (`cicd-platform`) | High (blast radius) | platform maintainers via PR + CODEOWNERS |

## 2. Identity design (the core control)

Two identity classes, separated by OIDC subject:

| Identity | Federated subject | Roles |
|---|---|---|
| `id-gha-portal-plan` | `repo:…@<ownerId>/…@<repoId>:pull_request` | Reader (sub), Storage Blob Data Reader (state containers) |
| `id-gha-portal-<env>` | `repo:…@<ownerId>/…@<repoId>:environment:<env>` | Contributor + RBAC Admin on own RG; Blob Data Contributor on own state container; Reader (sub) |

The approval gate is enforced by **Entra, not by YAML**: GitHub only mints an
`environment:<env>` subject for a job that passed that environment's approval, and the
deploy credential only accepts that subject. Editing a workflow cannot forge it.

### Immutable subjects (lesson AADSTS700213)
GitHub embeds the immutable owner-ID and repo-ID in the `sub` claim
(`repo:lesley-cyborg@122064840/azure-secure-webapp@1472492202:…`). We trust that exact
form. Name-only subjects are rejected by design: they are vulnerable to repo
rename/transfer squatting, where a recreated old name would silently inherit trust.

## 3. Controls enforced

- OIDC only; no long-lived client secrets in GitHub. IDs are variables, not secrets.
- Callers pin the platform to a release tag (`@v1.2.x`); platform uses semver + PRs.
- Caller sets the `permissions` ceiling; callee cannot exceed it. `id-token: write`
  granted explicitly; no `secrets: inherit`.
- Third-party actions pinned to commit SHAs; Dependabot proposes bumps (a human reviews).
- State: one container per env; remote backend with blob lease lock; plan uses
  `-lock=false` because a reader cannot take the lease.
- Inputs flow to shell via `env:`, never `${{ }}` inside `run:` (script-injection safe).
- SQL Entra admin is a variable (`entra_admin_object_id`), never
  `azurerm_client_config.current` (which would make the pipeline identity the DB admin).
- Tags are static (`env`, `managed-by`, `owner`); no per-run tag (avoids perpetual drift).

## 4. Accepted risks (documented, not hidden)

| Risk | Why accepted now | Production change |
|---|---|---|
| RBAC Admin at RG scope is unconstrained | Contained to own RG; needed because the stack creates role assignments | ABAC condition limiting assignable roles (Project 5) |
| Reader on whole subscription | Lets identities see other envs' metadata (names, not secrets) | Scope Reader per-RG |
| Plan identity can read prod/stage state | Single plan identity for all envs; same-repo PRs only | Scope plan blob-read to dev, or split plan identities (capstone) |
| State account publicly reachable | Laptop + GitHub-hosted runners need it | Self-hosted runner in VNet + private endpoint |
| Public repo: plan never uploaded as artifact | Artifacts are world-readable and contain secrets | Private repo + encrypted plan artifact; apply re-plans (residual: plan≠applied if main moved) |
| Solo reviewer can self-approve | Learning account | Enable "prevent self-review" in a team |

## 5. Deferred (tracked, not forgotten)

- SQL auditing to Log Analytics + vulnerability assessment → M6 / Project 5 (Defender).
- Blob-read auditing on state containers → M6 (tells you who read state).
- Customer-managed keys for regulated data → capstone.
- Private endpoints for Key Vault/SQL data-plane from runners → self-hosted runner module.

## 6. Known platform pitfalls

- Private-only Key Vault/SQL: control-plane changes work from hosted runners; data-plane
  (`azurerm_key_vault_secret`) returns 403. Do not manage secret values in Terraform.
- A shared identity across environments is worse: one compromised PR token would reach
  every environment. Per-env subjects + scopes contain the blast radius.