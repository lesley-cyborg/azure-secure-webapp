# Skills Mapping

How this project maps to certification areas and to common job-posting requirements.

- **Demonstrated** means built and verified in this repository.
- **Partial** means touched, but not enough to claim.
- **Not yet** means a gap to close elsewhere.

Exam objectives change. Check the official study guides before you plan your study time.

## AZ-104 (Microsoft Azure Administrator)

AZ-104 covers five domains. The exam is multiple choice and case-based, with heavy portal and CLI content. This project is Terraform-first, so use it as hands-on context, not as exam preparation by itself.

| Domain | Demonstrated | Partial | Not yet |
|---|---|---|---|
| Identities and governance | System-assigned managed identity. RBAC role assignments at resource scope. Resource groups. Tags and naming standard. Budget and cost alerts | Entra admin for SQL | Users, groups, and custom roles. Azure Policy and management locks (Project 5) |
| Storage | Storage account configuration (replication, TLS, public access, versioning, soft delete). Entra-based blob access | Shared keys disabled | SAS tokens, file shares, lifecycle policies, storage firewalls |
| Compute | App Service plan and web app. VNet integration. Zip deployment | | Virtual machines, scale sets, containers (Project 3), ARM and Bicep templates |
| Virtual networking | VNets and subnets. NSGs and rule priorities. Private endpoints. Private DNS zones and VNet links. Subnet delegation. Address planning | | Peering, VPN, load balancers, Application Gateway, Azure Firewall, user-defined routes |
| Monitoring and maintenance | | Log Analytics and diagnostic settings (in progress) | KQL, alerts, Azure Backup and Recovery Services (Projects 4 and 6) |

## Terraform Associate (004)

Version 004 replaced 003 in January 2026 and tests Terraform 1.12, with added coverage of HCP Terraform, lifecycle rules, custom validation, and ephemeral values. The exam is one hour. Confirm the objective list and details on HashiCorp's site.

| Topic | Demonstrated | Not yet |
|---|---|---|
| IaC concepts | Declarative desired state, plan versus apply | |
| Providers | `required_providers`, version constraints (`~> 4.0`), committed lock file | Provider aliases, multiple provider configurations |
| Core workflow | `init`, `fmt`, `validate`, `plan -out`, `apply <planfile>`, `destroy`. Reading plan symbols (`+`, `~`, `-/+`) | |
| Configuration | Variables with types and defaults. Custom `validation` block. `locals`. Outputs. Data sources. `for_each`. Functions (`cidrsubnet`, `can`, `tostring`). Implicit dependencies | `count`, `dynamic` blocks, `depends_on`, `lifecycle` (precondition, postcondition, `prevent_destroy`, `ignore_changes`), sensitive and ephemeral values |
| Modules | Local modules with inputs and outputs. Modules declare providers but do not configure them | Registry modules, module versioning |
| State | Remote `azurerm` backend. Locking observed. Secure state storage. Drift detected by `plan` | `terraform state` commands, `import`, `moved` blocks, workspaces |
| Maintaining infrastructure | Partial-apply recovery, region change by variable | `-replace`, `TF_LOG` debugging |
| HCP Terraform | | Everything. Study it separately |

### Close the gaps (each takes about an hour)

1. Add a `lifecycle { precondition }` that checks the VNet CIDR is a /16
2. Create a resource group by hand, then bring it under management with `terraform import`
3. Rename a resource and keep state consistent with a `moved` block
4. Force a rebuild with `terraform apply -replace=<address>`
5. Run `TF_LOG=DEBUG` on a failing plan and read the output
6. Create a free HCP Terraform account and move one workspace there

## Job-posting keywords

| Posting phrase | Evidence in this repo |
|---|---|
| Terraform, Infrastructure as Code | Three modules, remote state, pinned providers |
| Azure networking, VNet, NSG | Segmented VNet with per-tier NSG rules |
| Private Link, private endpoints | SQL and Key Vault behind private endpoints with private DNS |
| Azure Key Vault, secrets management | RBAC vault, purge protection, private access only |
| Managed identity, RBAC, least privilege | System-assigned identity with one scoped role |
| Azure SQL | Serverless database, Entra-only auth, public access off |
| App Service | Linux plan, VNet integration, HTTPS only, zip deploy |
| Security hardening | Deny-by-default NSGs, TLS 1.2, no keys, no basic-auth publishing (in progress) |
| Cost management | Budget alerts, serverless SQL, ephemeral environment |
| Tagging and governance | Naming standard and required tags from one source |
| Git and documentation | Public repository with README and architecture document |

## Not covered by this project (AZ-400 and later projects)

CI/CD pipelines, approvals and environments, container registries and Kubernetes, alerting and dashboards, Azure Policy, Defender for Cloud, and disaster recovery.