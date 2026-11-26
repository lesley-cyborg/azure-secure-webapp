# Architecture

## Business problem

A fintech startup is moving an internal customer portal to Azure. The auditor requires:

- No publicly reachable database
- No secrets in code or configuration
- Network segmentation that is enforced by the platform, not by convention
- Every resource traceable to an owner and environment for cost reporting

This repository implements that environment as Terraform, built as reusable modules so dev, stage, and prod differ only by input values.

## Target architecture

```mermaid
flowchart TB
  U(["Internet users"]) -->|HTTPS| APP

  subgraph RG["Resource group: rg-portal-dev-uks"]
    APP["App Service<br/>system-assigned managed identity"]

    subgraph VNET["vnet-portal-dev-uks  10.10.0.0/16"]
      subgraph SA["snet-app  10.10.1.0/24<br/>delegated to App Service"]
        VI["VNet integration"]
      end
      subgraph SP["snet-pe  10.10.2.0/24<br/>NSG: inbound 1433/443 from snet-app only"]
        PESQL["Private endpoint: SQL"]
        PEKV["Private endpoint: Key Vault"]
      end
    end

    SQL["Azure SQL<br/>public access disabled, Entra auth"]
    KV["Key Vault<br/>RBAC, public access disabled"]
    DNS["Private DNS zones"]
    LAW["Log Analytics<br/>diagnostic settings"]
  end

  APP --- VI
  VI -->|1433| PESQL --> SQL
  VI -->|443| PEKV --> KV
  DNS -.-> PESQL
  DNS -.-> PEKV
  SQL -.-> LAW
  KV -.-> LAW
```

## Build status

Only components marked **Done** are deployed by the code in this repo today.

| Stage | Component | Status |
|---|---|---|
| 1 | Hardened remote state (storage account, Entra auth, versioning) | Done |
| 2 | VNet, subnets, per-tier NSGs (`modules/network`) | Done |
| 3 | Azure SQL, Key Vault, private endpoints, private DNS | Planned |
| 4 | App Service with managed identity and VNet integration | Planned |
| 5 | Diagnostics, budget alert, hardening review | Planned |

## Network design

### Address plan

Each environment gets its own non-overlapping /16 so VNets can be peered later.

| Range | Use |
|---|---|
| `10.0.0.0/16` | Reserved for shared services / future hub |
| `10.10.0.0/16` | dev |
| `10.20.0.0/16` | stage |
| `10.30.0.0/16` | prod |

Subnets are /24 blocks derived with `cidrsubnet(vnet_cidr, 8, n)`, so subnet number 1 is always the app tier and 2 is always private endpoints, in every environment.

### Subnets

| Subnet | Offset | Purpose |
|---|---|---|
| `snet-app` | `.1.0/24` | App Service VNet integration (delegated to `Microsoft.Web/serverFarms`) |
| `snet-pe` | `.2.0/24` | Private endpoints for SQL and Key Vault; default outbound access disabled |

### NSG rules

| NSG | Priority | Direction | Action | Source to destination | Ports |
|---|---|---|---|---|---|
| app | 100 | Outbound | Allow | `snet-app` to `168.63.129.16` (Azure DNS) | 53 |
| app | 110 | Outbound | Allow | `snet-app` to `snet-pe` | 1433, 443 |
| app | 4000 | Outbound | Deny | any to `VirtualNetwork` | any |
| pe | 100 | Inbound | Allow | `snet-app` to `snet-pe` | 1433, 443 |
| pe | 4000 | Inbound | Deny | any to any | any |

The explicit deny rules at 4000 are required because Azure's default `AllowVnetInBound` (65000) would otherwise let any VNet resource reach the private endpoints.

## Design decisions

| Decision | Reason | Trade-off |
|---|---|---|
| Private endpoints, not service endpoints | The PaaS service gets a private IP, so public access can be fully disabled | Cost per endpoint and extra DNS configuration |
| `private_endpoint_network_policies = "Enabled"` on `snet-pe` | Makes NSG rules apply to private endpoint traffic | None significant |
| Managed identity and Entra auth for SQL | No passwords to store, leak, or rotate | Requires Entra admin setup |
| Key Vault with Azure RBAC | One access model, auditable through Azure activity logs | Role assignments needed per identity |
| One NSG per subnet | Tier rules can be changed independently | More resources to manage |
| Remote state with Entra auth, shared keys disabled | No storage account key to leak; state is versioned and soft-deleted | Requires a role assignment to use |
| Modules for each tier | Same code deployed to every environment | Slightly more indirection |

## Naming and tagging

Names follow `{type}-{workload}-{env}-{region_code}`, for example `rg-portal-dev-uks` and `vnet-portal-dev-uks`. Storage account names omit hyphens and add a random suffix because they must be globally unique, lowercase, and at most 24 characters.

Required tags on every resource: `owner`, `env`, `managed-by`. Tags are defined once in `locals` and passed down to modules.

## Terraform state

State lives in a dedicated storage account created by `bootstrap/` (local state, run once):

- Blob versioning and 30-day soft delete
- TLS 1.2 minimum, no public blob access, shared access keys disabled
- Access through Entra ID with the Storage Blob Data Contributor role
- State locking through blob leases

`envs/dev` reads and writes state at key `dev/terraform.tfstate`.

## Cost control

- VNets, subnets, and NSGs have no cost
- Planned: serverless SQL with auto-pause and a small App Service plan in dev, plus a budget alert

## Repository structure

```
.
├── bootstrap/      # creates the remote state storage (local state, run once)
├── envs/
│   └── dev/        # environment entry point, remote backend
├── modules/
│   └── network/    # VNet, subnets, NSGs
├── docs/
│   └── architecture.md
└── README.md
```

## Known limitations

- Single region, no disaster recovery (covered in a later project)
- Deployed manually; CI/CD with plan and apply gates is the next project
- No policy-as-code or Defender for Cloud yet