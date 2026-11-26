terraform {
  required_version = ">= 1.9"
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
    container_name       = "tfstate"
    key                  = "dev/terraform.tfstate"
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
    env        = "dev"
    managed-by = "terraform"
  }
}

resource "azurerm_resource_group" "main" {
  name     = "rg-portal-dev-uks"
  location = "uksouth"
  tags     = local.tags
}