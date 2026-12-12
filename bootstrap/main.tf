terraform {
  required_version = ">= 1.9"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  features {}
  subscription_id     = var.subscription_id
  storage_use_azuread = true # use Entra ID, not keys, for storage data-plane calls
}

variable "subscription_id" {
  type = string
}

variable "workload" {
  type    = string
  default = "portal"
}

variable "region_code" {
  type    = string
  default = "uks"
}

variable "location" {
  type    = string
  default = "uksouth"
}

data "azurerm_client_config" "current" {}

resource "random_string" "suffix" {
  length  = 4
  upper   = false
  special = false
}

locals {
  rg_name = "rg-${var.workload}-tfstate-${var.region_code}"
  sa_name = "st${var.workload}tfstate${random_string.suffix.result}" # 19 chars, lowercase only
  tags = {
    owner      = "ninja"
    env        = "shared"
    managed-by = "terraform"
    purpose    = "terraform-state"
  }
}

resource "azurerm_resource_group" "tfstate" {
  name     = local.rg_name
  location = var.location
  tags     = local.tags
}

resource "azurerm_storage_account" "tfstate" {
  name                = local.sa_name
  resource_group_name = azurerm_resource_group.tfstate.name
  location            = azurerm_resource_group.tfstate.location

  account_tier             = "Standard"
  account_replication_type = "GRS"

  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true

  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 30
    }
    container_delete_retention_policy {
      days = 30
    }
  }

  tags = local.tags

  #checkov:skip=CKV_AZURE_59: State must be reachable from the operator laptop and GitHub-hosted runners. Entra auth required, per-env container RBAC. Prod: self-hosted runners and private endpoint.
  #checkov:skip=CKV2_AZURE_33: Same reason as CKV_AZURE_59. Prod: private endpoint.
  #checkov:skip=CKV_AZURE_33: Queue service is not used.
  #checkov:skip=CKV2_AZURE_1: Microsoft-managed keys are acceptable for lab state. Prod: customer-managed keys for regulated data.
}

resource "azurerm_storage_container" "tfstate" {
  name                  = "tfstate"
  storage_account_id    = azurerm_storage_account.tfstate.id
  container_access_type = "private"

  #checkov:skip=CKV2_AZURE_21: Deferred. Blob read auditing needs a diagnostic setting to Log Analytics in the observability milestone. Tracking issue <link>.
}

# Your identity needs data-plane rights to read/write state blobs
resource "azurerm_role_assignment" "state_rw" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

output "resource_group_name" {
  value = azurerm_resource_group.tfstate.name
}

output "storage_account_name" {
  value = azurerm_storage_account.tfstate.name
}

output "container_name" {
  value = azurerm_storage_container.tfstate.name
}