# Architecture

## 1. Business problem

A fintech startup is moving an internal customer portal to Azure. The auditor requires:

- No publicly reachable database
- No secrets in code or configuration
- Network segmentation that is enforced by the platform, not by convention
- Every resource traceable to an owner and environment for cost reporting

This repository implements that environment as Terraform. It is built from reusable modules, so dev, stage, and prod differ only by input values.

## 2. Build status

| Component | Status | Evidence |
|---|---|---|
| Hardened remote state (`bootstrap/`) | Done | State blob present, locking observed on plan/apply |
| Network module (VNet, subnets, NSGs) | Done | Subnets, rules, and NSG associations checked with `az` |
| Data module (SQL, Key Vault, private endpoints, private DNS) | Done | Endpoints approved, DNS records present, public access disabled |
| App module (App Service, managed identity, RBAC) | Done | `/diag` returns private IPs, TCP connected, Key Vault 200 |
| Hardening (basic-auth publishing off, diagnostics endpoint gated) | In progress | |
| Diagnostics (Log Analytics, Key Vault audit logs) | In progress | |
| Clean fault-injection results (NSG rule removed, role removed) | In progress | |

## 3. Architecture diagram

```mermaid
flowchart TB
  U(["Internet users"]) -->|HTTPS| APP

  subgraph RG["rg-portal-dev-san (southafricanorth)"]
    APP["App Service B1, Linux, Node 22<br/>system-assigned managed identity"]

    subgraph VNET["vnet-portal-dev-san 10.10.0.0/16"]
      subgraph SNAPP["snet-app 10.10.1.0/24<br/>delegated to App Service<br/>NSG: outbound to snet-pe only"]
        VI["VNet integration<br/>route all traffic"]
      end
      subgraph SNPE["snet-pe 10.10.2.0/24<br/>NSG: inbound 1433/443 from snet-app only"]
        PESQL["Private endpoint: SQL"]
        PEKV["Private endpoint: Key Vault"]
      end
    end

    SQL["Azure SQL serverless<br/>public access off, Entra-only auth"]
    KV["Key Vault<br/>RBAC, purge protection, public access off"]
    DNS["Private DNS zones<br/>privatelink.database.windows.net<br/>privatelink.vaultcore.azure.net"]
    LAW["Log Analytics<br/>(in progress)"]
  end

  subgraph STATE["rg-portal-tfstate-uks (uksouth)"]
    TF["Storage account: Terraform state<br/>Entra auth, versioning, shared keys off"]
  end

  APP --- VI
  VI -->|1433| PESQL --> SQL
  VI -->|443| PEKV --> KV
  DNS -.-> PESQL
  DNS -.-> PEKV
  KV -.-> LAW
  APP -.-> LAW
```

## 4. Network design

### Address plan

Each environment gets its own non-overlapping /16, so VNets can be peered later.

| Range | Use |
|---|---|
| `10.0.0.0/16` | Reserved for shared services / future hub |
| `10.10.0.0/16` | dev |
| `10.20.0.0/16` | stage |
| `10.30.0.0/16` | prod |

Subnets are /24 blocks derived with `cidrsubnet(vnet_cidr, 8, n)`. Subnet 1 is always the app tier and subnet 2 is always private endpoints, in every environment.

### Subnets

| Subnet | Range (dev) | Purpose |
|---|---|---|
| `snet-app` | `10.10.1.0/24` | App Service VNet integration, delegated to `Microsoft.Web/serverFarms` |
| `snet-pe` | `10.10.2.0/24` | Private endpoints for SQL and Key Vault. Default outbound access disabled. `private_endpoint_network_policies = Enabled` |

### NSG rules

| NSG | Priority | Direction | Action | Source to destination | Ports |
|---|---|---|---|---|---|
| app | 100 | Outbound | Allow | `snet-app` to `168.63.129.16` (Azure DNS) | 53 |
| app | 110 | Outbound | Allow | `snet-app` to `snet-pe` | 1433, 443 |
| app | 4000 | Outbound | Deny | any to `VirtualNetwork` | any |
| pe | 100 | Inbound | Allow | `snet-app` to `snet-pe` | 1433, 443 |
| pe | 4000 | Inbound | Deny | any to any | any |

The explicit deny rules at 4000 are required because Azure's default `AllowVnetInBound` (65000) would otherwise let any resource in the VNet reach the private endpoints.

## 5. Request and identity flow

1. A user reaches the App Service over HTTPS. This is the only public entry point.
2. The app resolves the SQL and Key Vault hostnames. The private DNS zones, linked to the VNet, return `10.10.2.x` addresses instead of public IPs.
3. Outbound traffic leaves through VNet integration and `snet-app`, where the app NSG allows only the PE subnet on 1433 and 443.
4. The PE NSG allows ingress only from `snet-app`. The private endpoint forwards to the service.
5. For Key Vault, the app requests a token from its managed identity and calls the vault. Azure RBAC authorizes the "Key Vault Secrets User" role.
6. SQL accepts Entra authentication only. The path is built and tested at the network layer. Mapping the app identity to a database user is a documented limitation (section 9).

## 6. Design decisions

| Decision | Reason | Trade-off |
|---|---|---|
| Private endpoints, not service endpoints | The PaaS service gets a private IP, so public access can be fully disabled | Hourly cost per endpoint and extra DNS configuration |
| `private_endpoint_network_policies = Enabled` on `snet-pe` | NSG rules apply to private endpoint traffic | None significant |
| Managed identity and Entra-only SQL auth | No passwords or connection strings to store, leak, or rotate | Requires Entra admin setup and a database user mapping |
| Key Vault with Azure RBAC | One access model, auditable | Role assignments needed per identity |
| One NSG per subnet | Tier rules change independently | More resources to manage |
| Route all outbound traffic through the VNet | The app NSG actually governs egress | Requires explicit allow rules for DNS and the data tier |
| Remote state with Entra auth and shared keys disabled | No account key to leak. Versioned and soft-deleted | Needs a role assignment to use |
| Separate `azurerm_subnet` resources, not inline subnets | Subnets have independent lifecycles. Avoids conflicts between inline and separate definitions | Slightly more code |
| Region as a variable | Switching region means changing two variables | Names must be built from variables everywhere |
| Serverless SQL with auto-pause | Compute cost only while active | Cold-start latency after a pause |

## 7. Security controls

| Control | Implementation |
|---|---|
| No public data tier | SQL and Key Vault: public network access disabled. Key Vault network ACL default deny |
| No stored credentials | SQL Entra-only auth. App uses a system-assigned managed identity. Storage shared keys disabled |
| Least privilege | App identity has only "Key Vault Secrets User" on one vault. Deployer has "Storage Blob Data Contributor" on the state account |
| Segmentation | Per-tier NSGs with explicit deny-by-default rules |
| Encryption in transit | TLS 1.2 minimum on SQL, storage, and the web app. HTTPS only on the app. FTPS disabled |
| Data protection | Key Vault purge protection and 7-day soft delete. State blob versioning and 30-day soft delete |
| Governance | Naming standard, three required tags, monthly budget alert |

## 8. Terraform structure

| Path | Role |
|---|---|
| `bootstrap/` | Creates the state storage account. Uses local state, run once |
| `envs/dev/` | Environment entry point. Remote backend. Wires modules together |
| `modules/network/` | VNet, subnets, NSGs, associations |
| `modules/data/` | SQL server and database, Key Vault, private DNS zones and links, private endpoints |
| `modules/app/` | App Service plan, web app, managed identity, role assignment |
| `modules/diagnostics/` | Log Analytics workspace and diagnostic settings (in progress) |
| `app/` | Dependency-free Node.js diagnostic probe |

Providers are pinned (`azurerm ~> 4.0`, `random ~> 3.6`), and `.terraform.lock.hcl` is committed. Modules declare required providers but never configure them.

## 9. Naming and tagging

Names follow `{type}-{workload}-{env}-{region_code}`, for example `rg-portal-dev-san` and `vnet-portal-dev-san`. Resources with global namespaces (storage account, SQL server, Key Vault, web app) add a 4-character random suffix. Storage account names omit hyphens.

Required tags on every taggable resource: `owner`, `env`, `managed-by`. They are defined once in `locals` and passed to modules.

## 10. Cost

Approximate figures. Verify with the Azure pricing calculator.

| Item | Estimate if left running |
|---|---|
| 2 private endpoints | about $7 to $8 per month each |
| App Service plan B1 | about $13 per month |
| 2 private DNS zones | about $0.50 per month each |
| SQL serverless (paused) | storage only |
| VNet, subnets, NSGs | free |

Running continuously, the dev environment costs about $30 per month, which is more than the $20 budget. It is therefore treated as ephemeral: destroy after each session and rebuild from code. A budget alert fires at 50% and 80% of $20 (actual) and at 100% (forecast).

## 11. Verification evidence

| Check | Result |
|---|---|
| Private endpoints | `Succeeded` / `Approved` |
| Private DNS A records | SQL `10.10.2.5`, Key Vault `10.10.2.4` |
| SQL and Key Vault public access | `Disabled` |
| Key Vault from an external laptop | `Forbidden` / `ForbiddenByConnection`, even with valid credentials |
| Name resolution from the laptop | Public IP via a `privatelink` CNAME chain |
| Name resolution from the app | `10.10.2.5` and `10.10.2.4` |
| TCP from the app to 1433 and 443 | Connected |
| Key Vault list call from the app (managed identity) | HTTP 200 |
| PE NSG rule removed | TCP timeouts while DNS still resolves (re-test pending, see below) |
| Key Vault role removed | HTTP 403 `ForbiddenByRbac` (clean re-test pending) |

Terraform reverts hand-made NSG and role changes on the next `apply`. The two fault-injection rows above are marked pending until each is run on its own, because overlapping failures mask each other.

## 12. Known limitations and hardening backlog

- **SQL database user:** the app's identity is not yet mapped to a contained database user. That step requires an admin session from inside the VNet, which a private-only server does not allow from a laptop. A VNet-connected CI/CD runner will solve it.
- **Secrets from Terraform:** with Key Vault public access off, Terraform on a laptop cannot create secrets. Same fix: a runner in the VNet.
- **Diagnostics endpoint:** `/diag` exposes internal addresses and exists for verification only. It is disabled by default through a setting.
- **SQL admin identity:** a single user account. Production should use an Entra group.
- **State storage network access:** public network access is on and protected by Entra auth only. A firewall or private endpoint is a backlog item.
- **Single region, no disaster recovery, manual deployment.** The capstone adds DR and the next project adds CI/CD with plan and apply gates.
- **Bootstrap state is local.** Record its details in the README and recreate or import if it is lost.