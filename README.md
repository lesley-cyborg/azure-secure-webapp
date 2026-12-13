# azure-secure-webapp

A hardened Azure web platform, provisioned **only** through a gated CI/CD pipeline.
No `terraform apply` from a laptop. No Azure credentials stored in GitHub.

This repo is the first consumer of [`cicd-platform`](https://github.com/lesley-cyborg/cicd-platform),
a reusable-workflow centre. All pipeline logic lives there, pinned to a release tag.

## Problems this solves

| Real problem | How this repo fixes it |
|---|---|
| Someone applies from a laptop with a long-lived service principal secret; nobody reviews it | Apply runs only in CI, only after a human approves the `dev` environment |
| Two engineers apply at once and corrupt state | Remote state in Azure Storage with a blob lease lock; `concurrency` group per environment |
| A GitHub secret leaks and grants permanent subscription access | OIDC federation — short-lived tokens, nothing to leak or rotate |
| Reviewers approve a PR without seeing what changes in Azure | Read-only `terraform plan` posted to the PR job summary |
| A PR author runs arbitrary code with cloud write access | PR plans use a **read-only** identity bound to the `pull_request` subject |
| "Who deployed this and what exactly is running?" | Every change is a commit → PR → reviewed plan → approved apply |

## Architecture

### Delivery pipeline

```mermaid
flowchart LR
  PR[Pull request] --> S[static: fmt, validate, tflint, checkov]
  S --> P[plan: identity=plan, subject=pull_request, READ-ONLY]
  P --> R[Reviewer reads plan in PR summary]
  R --> M[Merge to main]
  M --> G{dev environment approval}
  G --> A[apply: identity=dev, subject=environment:dev]
  A --> ST[(Remote state, blob lease lock)]
```

Static checks need no cloud credentials, so they run first and fail fast. The plan job
authenticates as a read-only identity. The apply job authenticates as a write identity
whose federated credential only accepts tokens minted **after** the environment approval.

### Infrastructure (dev)

```mermaid
flowchart TB
  U([Internet user]) -->|HTTPS only, TLS 1.2| APP["App Service<br/>app-portal-dev-san"]
  subgraph VNET["vnet-portal-dev-san 10.10.0.0/16"]
    subgraph SAPP["snet-app 10.10.1.0/24 (delegated)"]
      APP
    end
    subgraph SPE["snet-pe 10.10.2.0/24"]
      PEKV["Private Endpoint: vault"]
      PESQL["Private Endpoint: sqlServer"]
    end
  end
  APP -->|443| PEKV
  APP -->|1433| PESQL
  PEKV --> KV[("Key Vault<br/>public access disabled")]
  PESQL --> SQL[("Azure SQL DB serverless<br/>public access disabled")]
  APP --> LOG["Log Analytics<br/>0.5 GB/day cap"]
  KV --> LOG
```

App Service is VNet-integrated with `vnet_route_all_enabled`. NSGs allow only
app-tier → data-tier on 443/1433, allow Azure DNS, and deny other VNet outbound.
Key Vault and SQL have public network access disabled and are reachable only via
private endpoints. SQL uses Entra-only authentication.

## How plan and apply work

Two identity classes, separated by the OIDC **subject** claim:

| Identity | Federated subject | Permissions |
|---|---|---|
| `id-gha-portal-plan` | `repo:…@<ownerId>/…@<repoId>:pull_request` | `Reader` (subscription), App Service auth-settings list action (dev RG), `Storage Blob Data Reader` (state) |
| `id-gha-portal-dev` | `repo:…@<ownerId>/…@<repoId>:environment:dev` | `Contributor` + `RBAC Administrator` on `rg-portal-dev-san`; `Storage Blob Data Contributor` on `tfstate-dev` |

`stage` and `prod` have their own identities, resource groups and state containers.

**The approval gate is enforced by Entra, not by YAML.** GitHub only issues an
`environment:dev` subject to a job that passed that environment's protection rules,
and the dev credential accepts only that subject. Editing a workflow cannot forge it.

- `plan.yml` — on `pull_request`. No environment (so plans never wait for approval). Runs `-lock=false` because a reader cannot take a state lease.
- `apply.yml` — on push to `main` and `workflow_dispatch`. `environment: dev`, `concurrency` group prevents parallel applies, re-plans then applies the saved plan.
- `oidc-check.yml` — manual positive/negative proof that each identity can reach its own scope and is denied elsewhere.

Resource groups are created by `bootstrap-ci` and consumed here as a **data source**, so
`terraform destroy` removes the workload but never the group holding the pipeline's
role assignments.

## Layout

```
bootstrap-ci/          identities, resource groups, state containers, RBAC (remote state)
envs/dev/              dev composition + backend config
modules/
  network/             VNet, subnets, NSGs
  app/                 App Service plan + Linux web app
  data/                Key Vault, Azure SQL, private endpoints, DNS
  diagnostics/         Log Analytics + diagnostic settings
.github/workflows/     plan.yml, apply.yml, oidc-check.yml
docs/                  threat-model.md, checkov-decisions.md, adr/
```

## Quickstart

```powershell
# local read-only inspection (no apply from laptops)
az login
cd envs\dev
Copy-Item terraform.tfvars.example terraform.tfvars   # fill in values
terraform init
terraform validate
terraform plan
```

CI needs no local secrets. Repository **variables** hold the identity IDs; repository
**secrets** hold only `ALERT_EMAIL` and `ENTRA_ADMIN_LOGIN`. Non-secret config is passed
as `TF_VAR_*` so a clean clone can plan.

## Security model

- **OIDC only.** No client secrets, no certificates, nothing to rotate.
- **Least privilege per environment.** Write access scoped to one resource group and one state container.
- **Read-only PR plans.** `terraform plan` can execute code (e.g. `data "external"`), so a PR-time identity must never hold write access.
- **Immutable subjects.** Federated credentials trust GitHub's owner-ID/repo-ID form, resisting repo rename/transfer squatting.
- **Pinned supply chain.** Callers pin `cicd-platform@vX.Y.Z`; third-party actions pinned to commit SHAs; Dependabot proposes bumps for human review.
- **Explicit permissions.** The caller sets the `GITHUB_TOKEN` ceiling; no `secrets: inherit`.
- **Injection-safe.** Inputs reach the shell through `env:`, never `${{ }}` interpolated into `run:`.
- **Policy gates.** Checkov + TFLint + `fmt` + `validate` on every PR; suppressions carry written justifications (`docs/checkov-decisions.md`).
- **Production guardrail.** A `precondition` blocks Basic App Service SKUs when `env == "prod"`.

Known limitations are documented, not hidden — see [`docs/threat-model.md`](docs/threat-model.md).

## Cost

Dev is a lab, sized for cost, not resilience:

| Choice | Why | Production change |
|---|---|---|
| App Service **B1**, single instance | Cheapest always-on tier | Premium v3 + zone redundancy + scale-out (enforced by precondition) |
| SQL **serverless GP_S_Gen5_1**, 0.5–1 vCore, auto-pause 60 min | Bills only when used | Provisioned or higher serverless tier, zone-redundant |
| Log Analytics **0.5 GB/day cap**, 30-day retention | Hard ingestion ceiling | Higher cap, longer retention |
| No zone redundancy | Cost | `zone_redundant = true` |

Estimated **~$1–1.50/day** while dev is up. Verify actual spend in Cost Management —
don't trust an estimate. A **$20/month resource-group budget** with alerts is provisioned
as a backstop.

**Tear down after each session:**
```powershell
cd envs\dev
terraform destroy
```
The resource group survives (owned by `bootstrap-ci`). Key Vault has purge protection and
7-day soft-delete; the random name suffix avoids collisions on rebuild.

## Results

Measured on this repo:

| Metric | Value |
|---|---|
| Static gates (`fmt`, `validate`, TFLint, Checkov) | **24 s** |
| Read-only plan incl. OIDC auth + state read | **23 s** |
| Approved apply, 25 resources created | **6 m 03 s** (run 6 m 08 s) |
| Checkov posture | **88 passed → 0 failed**, ~20 documented suppressions |
| Plan correctness | `25 to add, 0 to change, 0 to destroy`; resource group absent from plan |
| State growth after first pipeline apply | 325 B → **72,847 B** |
| Azure credentials stored in GitHub | **0** |

Incidents found and fixed by the pipeline (details in `docs/threat-model.md`):
1. `AADSTS700213` — GitHub's immutable OIDC subject vs name-only federated credentials.
2. `AzureCli Authorizer` fallback — a missing/scoped repository variable left `ARM_CLIENT_ID` blank.
3. SQL Entra admin sourced from `azurerm_client_config.current` would have made the **pipeline identity** the database admin. Caught in plan review, fixed to a variable.

### Verification status

Verified: static + plan green on PR; approved apply green on `main`; state written by CI;
resources present in Azure; per-identity RBAC scopes confirmed via `az role assignment list`.

Pending evidence (tracked, not claimed): required-status-check enforcement screenshot,
`oidc-check` positive/negative run, and the subject-mismatch break test.

## Docs

- [Threat model](docs/threat-model.md)
- [Checkov decisions](docs/checkov-decisions.md)
- ADRs: [GitHub Actions](docs/adr/0001-github-actions-over-jenkins.md) · [OIDC](docs/adr/0002-oidc-over-client-secrets.md) · [Identity per environment](docs/adr/0003-one-identity-per-environment.md)

## Roadmap

M4 signed container images (SBOM + cosign) · M5 dev→stage→prod promotion with slot swap and
rollback · M6 auditing + DORA metrics · self-hosted runner inside the VNet for data-plane access.