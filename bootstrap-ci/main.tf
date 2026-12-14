terraform {
  required_version = ">= 1.9"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }

  # Same two values as the backend block in envs/dev/main.tf
  backend "azurerm" {
    resource_group_name  = "rg-portal-tfstate-uks"
    storage_account_name = "stportaltfstatebvuw"
    container_name       = "tfstate"
    key                  = "bootstrap-ci/terraform.tfstate"
    use_azuread_auth     = true
  }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
}

data "azurerm_client_config" "current" {}

data "azurerm_storage_account" "state" {
  name                = var.state_storage_account_name
  resource_group_name = var.state_resource_group_name

  #checkov:skip=CKV_AZURE_59: Laptop and GitHub-hosted runners need public reachability. Prod: self-hosted runners in VNet + private endpoint.
  #checkov:skip=CKV_AZURE_33: Queue service is unused.
  #checkov:skip=CKV2_AZURE_1: Microsoft-managed keys fine for lab. Customer-managed keys for regulated data.
  # ...
}

locals {
  envs = toset(["dev", "stage", "prod"])
  tags = {
    owner      = "ninja"
    managed-by = "terraform"
  }
}

# --- Resource groups: one per environment, plus one for the CI identities ---
resource "azurerm_resource_group" "env" {
  for_each = local.envs
  name     = "rg-${var.workload}-${each.key}-${var.region_code}"
  location = var.location
  tags     = merge(local.tags, { env = each.key })
}

resource "azurerm_resource_group" "ci" {
  name     = "rg-${var.workload}-ci-${var.region_code}"
  location = var.location
  tags     = merge(local.tags, { env = "shared" })
}

# --- One identity per environment ---
resource "azurerm_user_assigned_identity" "deploy" {
  for_each            = local.envs
  name                = "id-gha-${var.workload}-${each.key}"
  resource_group_name = azurerm_resource_group.ci.name
  location            = azurerm_resource_group.ci.location
  tags                = merge(local.tags, { env = each.key })
}

# GitHub OIDC: only jobs running in this repo AND this environment can use it
resource "azurerm_federated_identity_credential" "deploy" {
  for_each                  = local.envs
  name                      = "github-${each.key}"
  user_assigned_identity_id = azurerm_user_assigned_identity.deploy[each.key].id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:${var.github_owner}/${var.github_repo}:environment:${each.key}"

  #checkov:skip=CKV_AZURE_59: Laptop and GitHub-hosted runners need public reachability. Prod: self-hosted runners in VNet + private endpoint.
  #checkov:skip=CKV_AZURE_33: Queue service is unused.
  #checkov:skip=CKV2_AZURE_1: Microsoft-managed keys fine for lab. Customer-managed keys for regulated data.
  # ...
}

# --- State isolation: one container per environment ---
resource "azurerm_storage_container" "env_state" {
  for_each              = local.envs
  name                  = "tfstate-${each.key}"
  storage_account_id    = data.azurerm_storage_account.state.id
  container_access_type = "private"

  #checkov:skip=CKV2_AZURE_21: Blob read auditing via diagnostic setting deferred to M6. Tracked in GitHub Issues.
  # ...
}

# --- Permissions ---
resource "azurerm_role_assignment" "contributor" {
  for_each             = local.envs
  scope                = azurerm_resource_group.env[each.key].id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.deploy[each.key].principal_id
}

# Needed because the stack creates role assignments (app identity to Key Vault)
resource "azurerm_role_assignment" "rbac_admin" {
  for_each             = local.envs
  scope                = azurerm_resource_group.env[each.key].id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azurerm_user_assigned_identity.deploy[each.key].principal_id
}

resource "azurerm_role_assignment" "reader" {
  for_each             = local.envs
  scope                = "/subscriptions/${var.subscription_id}"
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.deploy[each.key].principal_id
}

resource "azurerm_role_assignment" "state" {
  for_each             = local.envs
  scope                = azurerm_storage_container.env_state[each.key].id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.deploy[each.key].principal_id
}

resource "azurerm_user_assigned_identity" "plan" {
  name                = "id-gha-${var.workload}-plan"
  resource_group_name = azurerm_resource_group.ci.name
  location            = azurerm_resource_group.ci.location
  tags                = merge(local.tags, { env = "shared" })
}

resource "azurerm_federated_identity_credential" "plan" {
  name                      = "github-pull-request"
  user_assigned_identity_id = azurerm_user_assigned_identity.plan.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:${var.github_owner}@${var.github_owner_id}/${var.github_repo}@${var.github_repo_id}:pull_request"
}

resource "azurerm_role_assignment" "plan_reader" {
  scope                = "/subscriptions/${var.subscription_id}"
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.plan.principal_id
}

resource "azurerm_role_definition" "plan_app_service_auth_reader" {
  name        = "App Service Auth Settings Reader"
  scope       = "/subscriptions/${var.subscription_id}"
  description = "Allows the Terraform plan identity to read App Service authentication settings."

  permissions {
    actions     = ["Microsoft.Web/sites/config/list/action"]
    not_actions = []
  }

  assignable_scopes = ["/subscriptions/${var.subscription_id}"]
}

resource "azurerm_role_assignment" "plan_app_service_auth_reader" {
  scope              = azurerm_resource_group.env["dev"].id
  role_definition_id = azurerm_role_definition.plan_app_service_auth_reader.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.plan.principal_id
}

resource "azurerm_role_assignment" "plan_state" {
  for_each             = local.envs
  scope                = azurerm_storage_container.env_state[each.key].id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azurerm_user_assigned_identity.plan.principal_id
}