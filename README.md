# azure-secure-webapp

A secure multi-tier web application on Azure, built entirely with Terraform. The data tier has no public endpoints, nothing authenticates with a password or key, and every resource is named, tagged, and costed.

> Personal portfolio project. Built to practice Infrastructure as Code and Azure security design, not a production system.

## The problem

A fintech startup is moving an internal customer portal to Azure. The auditor requires no publicly reachable database, no secrets in code or configuration, enforced network segmentation, and every resource traceable to an owner and environment.

## Architecture

```mermaid
flowchart LR
  U(["Internet"]) -->|HTTPS| APP["App Service<br/>managed identity"]
  APP -->|VNet integration| A["snet-app 10.10.1.0/24"]
  A -->|1433| P1["Private endpoint: SQL"]
  A -->|443| P2["Private endpoint: Key Vault"]
  P1 --> SQL["Azure SQL<br/>public access off"]
  P2 --> KV["Key Vault<br/>public access off"]
  DNS["Private DNS zones"] -.-> P1
  DNS -.-> P2
```

Full design, address plan, NSG rules, and decisions: [docs/architecture.md](docs/architecture.md).

## What it demonstrates

- **Network segmentation:** VNet with two subnets and per-tier NSGs that deny by default
- **Private connectivity:** private endpoints and private DNS zones for Azure SQL and Key Vault, with public access disabled
- **Passwordless design:** system-assigned managed identity, RBAC, Entra-only SQL authentication, no storage account keys
- **Reusable modules:** `network`, `data`, and `app` modules driven by variables, with names and tags built in one place
- **Safe state handling:** remote state in a hardened, versioned, Entra-authenticated storage account with locking
- **Cost control:** a budget alert, serverless SQL with auto-pause, and an environment designed to be destroyed and rebuilt

## Repository structure

```
.
├── bootstrap/          # creates the state storage (local state, run once)
├── envs/
│   └── dev/            # environment entry point and remote backend
├── modules/
│   ├── network/        # VNet, subnets, NSGs
│   ├── data/           # SQL, Key Vault, private DNS, private endpoints
│   ├── app/            # App Service, managed identity, RBAC
│   └── diagnostics/    # Log Analytics and diagnostic settings (in progress)
├── app/                # small Node.js probe used to verify private connectivity
├── docs/
│   ├── architecture.md
│   └── skills-mapping.md
└── README.md
```

## Prerequisites

- An Azure subscription where you can create role assignments (Owner)
- Azure CLI, signed in with `az login`
- Terraform 1.9 or later
- PowerShell (commands below use it)

## Getting started

**1. Bootstrap the remote state (one time)**

```powershell
cd bootstrap
$env:TF_VAR_subscription_id = "<your-subscription-id>"
terraform init
terraform plan -out=tfplan
terraform apply tfplan
terraform output
```

**2. Configure the dev environment**

Copy the three outputs into the `backend "azurerm"` block in `envs/dev/main.tf`. Backend blocks cannot use variables.

```powershell
cd ..\envs\dev
Copy-Item terraform.tfvars.example terraform.tfvars   # then edit with your values
```

**3. Deploy**

```powershell
terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

SQL provisioning is restricted in some regions for some subscriptions. If you see `ProvisioningDisabled`, change the `location` and `region_code` variable defaults and run again.

**4. Deploy the probe app and verify**

```powershell
cd ..\..
Compress-Archive -Path app\* -DestinationPath app.zip -Force
az webapp deploy -g rg-portal-dev-san -n $(terraform -chdir=envs/dev output -raw app_name) --src-path app.zip --type zip
Invoke-RestMethod "$(terraform -chdir=envs/dev output -raw app_url)/diag" | ConvertTo-Json -Depth 6
```

**5. Tear down when finished**

```powershell
cd envs\dev
terraform destroy
```

Private endpoints and the App Service plan bill continuously, so destroy the environment after each session. State lives in the separate bootstrap resource group and is not affected.

## Verification

Checked from inside the VNet (through the app) and from outside (a laptop on the internet):

| Check | Result |
|---|---|
| Private endpoints | `Succeeded` / `Approved` |
| SQL and Key Vault public access | `Disabled` |
| Key Vault from outside the VNet | `ForbiddenByConnection`, even with valid credentials |
| Name resolution from outside | Public IP |
| Name resolution from the app | `10.10.2.x` (private) |
| App to SQL (1433) and Key Vault (443) | TCP connected |
| App to Key Vault with managed identity | HTTP 200 |

More detail and the fault-injection tests are in [docs/architecture.md](docs/architecture.md#11-verification-evidence).

## Cost

Left running 24/7 the dev environment is roughly $30 per month (two private endpoints, a B1 App Service plan, private DNS zones). It is meant to be destroyed after use. A $20 monthly budget alert is deployed with the environment. Figures are estimates, so check the Azure pricing calculator.

## Known limitations

- The app's identity is not yet mapped to a SQL database user. That needs an admin session from inside the VNet, so it will be handled by a VNet-connected CI/CD runner.
- The `/diag` endpoint exposes internal addresses. It exists for verification only and is controlled by a setting.
- Single region, no disaster recovery, manual deployment.
- The state storage account relies on Entra authentication only, with no network firewall yet.

## Roadmap

1. CI/CD with GitHub Actions, OIDC, plan and apply gates, and dev/stage/prod environments
2. Containers and Kubernetes
3. Observability and alerting
4. Policy as code and Defender for Cloud
5. High availability and disaster recovery