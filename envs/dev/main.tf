terraform {
  required_version = ">= 1.11"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }

  # Backend blocks are read before variables exist, so values must be literals
  backend "azurerm" {
    resource_group_name  = "rg-portal-tfstate-uks"
    storage_account_name = "stportaltfstatebvuw"
    container_name       = "tfstate-dev"
    key                  = "terraform.tfstate"
    use_azuread_auth     = true
  }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
}

variable "subscription_id" {
  type = string
}

locals {
  tags = {
    owner      = "ninja"
    env        = var.env
    managed-by = "terraform"
  }
}

data "azurerm_resource_group" "main" {
  name = "rg-${var.workload}-${var.env}-${var.region_code}"
}

module "network" {
  source = "../../modules/network"

  workload            = var.workload
  env                 = var.env
  region_code         = var.region_code
  location            = data.azurerm_resource_group.main.location
  resource_group_name = data.azurerm_resource_group.main.name
  vnet_cidr           = "10.10.0.0/16"
  tags                = local.tags
}

variable "alert_email" {
  type      = string
  sensitive = true
}

variable "entra_admin_login" {
  type      = string
  sensitive = true
}

variable "budget_start_date" {
  type    = string
  default = "2026-12-01T00:00:00Z" # must be the first day of a month
}

variable "workload" {
  type    = string
  default = "portal"
}

variable "env" {
  type    = string
  default = "dev"
}

variable "location" {
  type    = string
  default = "southafricanorth"
}

variable "region_code" {
  type    = string
  default = "san"
}

variable "entra_admin_object_id" { type = string }

module "data" {
  source = "../../modules/data"

  workload            = var.workload
  env                 = var.env
  region_code         = var.region_code
  location            = data.azurerm_resource_group.main.location
  resource_group_name = data.azurerm_resource_group.main.name
  vnet_id             = module.network.vnet_id
  pe_subnet_id        = module.network.pe_subnet_id
  entra_admin_login   = var.entra_admin_login
  entra_admin_object_id = var.entra_admin_object_id
  tags                = local.tags
}

module "app" {
  source = "../../modules/app"

  workload            = var.workload
  env                 = var.env
  region_code         = var.region_code
  location            = data.azurerm_resource_group.main.location
  resource_group_name = data.azurerm_resource_group.main.name
  app_subnet_id       = module.network.app_subnet_id
  key_vault_id        = module.data.key_vault_id
  key_vault_uri       = module.data.key_vault_uri
  sql_server_fqdn     = module.data.sql_server_fqdn
  tags                = local.tags
  enable_diag         = true # lab only: turn off before real use.
}

module "diagnostics" {
  source = "../../modules/diagnostics"

  workload            = var.workload
  env                 = var.env
  region_code         = var.region_code
  location            = data.azurerm_resource_group.main.location
  resource_group_name = data.azurerm_resource_group.main.name
  key_vault_id        = module.data.key_vault_id
  app_id              = module.app.app_id
  tags                = local.tags
}

output "app_name" {
  value = module.app.app_name
}



resource "azurerm_consumption_budget_resource_group" "dev" {
  name              = "budget-portal-dev"
  resource_group_id = data.azurerm_resource_group.main.id
  amount            = 20
  time_grain        = "Monthly"

  time_period {
    start_date = var.budget_start_date
  }

  notification {
    enabled        = true
    threshold      = 50
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = [var.alert_email]
  }

  notification {
    enabled        = true
    threshold      = 80
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = [var.alert_email]
  }

  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThan"
    threshold_type = "Forecasted"
    contact_emails = [var.alert_email]
  }
}

output "vnet_id" {
  value = module.network.vnet_id
}

output "app_url" {
  value = "https://${module.app.default_hostname}"
}
