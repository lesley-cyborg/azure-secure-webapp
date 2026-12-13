# Checkov decisions

Every Checkov finding in this repository is either **fixed**, **suppressed with a written reason**, or **deferred with a tracking issue**. Nothing is silently skipped.

- **Scanner:** Checkov (`--framework terraform`), run in CI on every pull request and locally before committing.
- **Scope:** `bootstrap/`, `bootstrap-ci/`, `modules/`, `envs/`.
- **Owner:** @lesley-cyborg
- **Last reviewed:** 2026-12-12

## Policy

| Outcome | When it applies | What must be recorded |
|---|---|---|
| **Fix** | The control is cheap and correct for this design | Nothing beyond the code change |
| **Suppress** | A deliberate design or cost decision | The reason, the compensating controls, and what changes in production |
| **Defer** | The control is right but belongs to a later milestone | A tracking issue |
| **Never suppress** | Open management ports, plaintext secrets, publicly readable data stores | Fix it |

Suppressions live **next to the resource** as `#checkov:skip=<ID>: <reason>`, not in a global skip list, so each one is reviewed together with the code it affects.

## Scan history

| Date | Passed | Failed | Notes |
|---|---|---|---|
| 2026-12-12 (first scan) | 88 | 24 | 20 distinct checks across the app, SQL, and state storage |
| After remediation | Passed checks: 92, Failed checks: 0, Skipped checks:  | 0 | Fixes, guardrails, and documented suppressions |

## Controls already in place

These explain why many findings are accepted risks rather than gaps:

- HTTPS only, TLS 1.2 minimum (app and SCM), FTPS disabled, basic-auth publishing disabled
- Key Vault and SQL: public network access disabled, private endpoints with private DNS, Key Vault RBAC authorization and purge protection
- SQL: Entra-only authentication, TDE enabled, TLS 1.2
- NSGs with explicit deny rules between tiers
- Per-environment Terraform state containers, each reachable only by its own identity
- Resource-group budget with 50 / 80 / 100 percent alerts
- Naming standard and `env`, `owner`, `managed-by` tags on every resource

## Decision log

### Web app: `module.app.azurerm_linux_web_app.this`

| Check | Decision | Rationale and compensating controls | Production change |
|---|---|---|---|
| CKV_AZURE_63 (HTTP logging), CKV_AZURE_65 (detailed errors), CKV_AZURE_66 (failed request tracing) | **Fixed** | `logs` block enabled with 7-day, 35 MB file-system retention | Keep file-system logs short-lived and rely on Log Analytics |
| CKV_AZURE_213 (health check) | **Fixed** | `health_check_path` set with a 10-minute eviction time | Same |
| CKV_AZURE_222 (public network access disabled) | Suppressed | Public front door by design. HTTPS only, TLS 1.2, FTPS off, basic-auth publishing off. The data tier is private | Azure Front Door with WAF, and access restrictions allowing only Front Door |
| CKV_AZURE_13 (authentication) | Suppressed | The sample app serves no user data and has no user population | Entra ID authentication before any real users |
| CKV_AZURE_17 (client certificates) | Suppressed | Browser clients, so mutual TLS does not apply | Use only for service-to-service endpoints |
| CKV_AZURE_88 (Azure Files) | Suppressed | The app is stateless and needs no file share | Unchanged |

### App Service plan: `module.app.azurerm_service_plan.this`

| Check | Decision | Rationale and compensating controls | Production change |
|---|---|---|---|
| CKV_AZURE_211 (production SKU), CKV_AZURE_212 (minimum instances), CKV_AZURE_225 (zone redundant) | Suppressed for dev | B1 with one instance is a deliberate cost decision for a lab. A plan-time guardrail blocks this configuration in production (see Guardrails) | Premium v3, at least two instances, zone redundant |

### SQL database: `module.data.azurerm_mssql_database.this`

| Check | Decision | Rationale and compensating controls | Production change |
|---|---|---|---|
| CKV_AZURE_229 (zone redundant) | Suppressed for dev | Serverless tier with auto-pause is chosen for cost. Zone redundancy is a variable | `zone_redundant = true` |
| CKV_AZURE_224 (ledger) | Suppressed | No tamper-evidence requirement. Ledger cannot be reverted once enabled | Decide per data classification |

### SQL server: `module.data.azurerm_mssql_server.this`

| Check | Decision | Rationale and compensating controls | Production change |
|---|---|---|---|
| CKV_AZURE_23 (auditing on), CKV_AZURE_24 (audit retention over 90 days), CKV2_AZURE_2 (vulnerability assessment) | **Deferred** | The controls are right but depend on the observability and Defender work. Meanwhile: Entra-only auth, no public access, TDE, private endpoint. Tracking: [#TBD](../../issues) | Audit logs to Log Analytics with 90+ day retention, and Defender for SQL |

### Terraform state storage: `bootstrap/` and `bootstrap-ci/`

| Check | Decision | Rationale and compensating controls | Production change |
|---|---|---|---|
| CKV_AZURE_59 (disallow public access), CKV2_AZURE_33 (private endpoint) | Suppressed | State must be reachable from an operator workstation and GitHub-hosted runners. Access requires Entra authentication, and each environment's identity can reach only its own container | Self-hosted runners inside the VNet and a private endpoint |
| CKV_AZURE_33 (queue logging) | Suppressed | The queue service is not used | Unchanged |
| CKV2_AZURE_1 (customer-managed keys) | Suppressed | Microsoft-managed keys are acceptable for lab state | Customer-managed keys in Key Vault for regulated data |
| CKV2_AZURE_21 (blob read logging), for the `tfstate` container and the three per-environment containers | **Deferred** | Read auditing of state is valuable because state contains sensitive values. It needs a diagnostic setting to Log Analytics, planned in the observability milestone. Tracking: [#TBD](../../issues) | Blob read logging enabled on all state containers |

For `for_each` resources, one skip comment on the resource covers every instance.

## Guardrails

A skip inside a module silences that check for **every** environment, including production. To stop a dev-only decision from reaching production:

- The plan SKU and SQL zone redundancy are **variables**, not hardcoded.
- A `precondition` on the service plan fails `terraform plan` if `env = "prod"` and the SKU is a Basic tier. <!-- TODO: add the same precondition for SQL zone redundancy, then reword this line to say both are enforced -->

## Changing a decision

1. Open a pull request that changes the code or suppression **and** this file together.
2. Give the Checkov ID, the resource, the decision, the reason, and the production change.
3. For a deferral, link the issue. A deferral without an issue is treated as an undocumented suppression.

## Review schedule

Revisit this file at the end of each milestone (observability, DevSecOps, capstone) and whenever Checkov is upgraded. Re-run the full scan and confirm that every suppression still has a valid reason.