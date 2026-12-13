resource "random_string" "suffix" {
  length  = 4
  upper   = false
  special = false
}

locals {
  name_suffix = "${var.workload}-${var.env}-${var.region_code}"
}

resource "azurerm_service_plan" "this" {
  name                = "asp-${local.name_suffix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  os_type             = "Linux"
  sku_name            = var.sku_name
  tags                = var.tags

  lifecycle {
    precondition {
      condition     = var.env != "prod" || !startswith(var.sku_name, "B")
      error_message = "Production must not use Basic SKUs: no zone redundancy or scale-out."
    }
  }

  #checkov:skip=CKV_AZURE_211: Dev uses B1 as a deliberate cost choice. A precondition blocks Basic SKUs when env is prod. Prod: Premium v3.
  #checkov:skip=CKV_AZURE_212: Dev runs a single instance for cost. Prod: at least two instances.
  #checkov:skip=CKV_AZURE_225: Zone redundancy needs Premium v3. Prod: zone redundant.
}

resource "azurerm_linux_web_app" "this" {
  name                                           = "app-${local.name_suffix}-${random_string.suffix.result}"
  resource_group_name                            = var.resource_group_name
  location                                       = var.location
  service_plan_id                                = azurerm_service_plan.this.id
  https_only                                     = true
  virtual_network_subnet_id                      = var.app_subnet_id
  ftp_publish_basic_authentication_enabled       = false
  webdeploy_publish_basic_authentication_enabled = false

  identity {
    type = "SystemAssigned"
  }

  site_config {
    always_on                         = true
    ftps_state                        = "Disabled"
    minimum_tls_version               = "1.2"
    http2_enabled                     = true
    vnet_route_all_enabled            = true
    health_check_path                 = var.health_check_path
    health_check_eviction_time_in_min = var.health_check_path == null ? null : 10

    application_stack {
      node_version = "22-lts"
    }
  }

  app_settings = {
    SQL_FQDN    = var.sql_server_fqdn
    KV_URI      = var.key_vault_uri
    ENABLE_DIAG = tostring(var.enable_diag)
  }

  logs {
    detailed_error_messages = true
    failed_request_tracing  = true
    http_logs {
      file_system {
        retention_in_days = 7
        retention_in_mb   = 35
      }
    }
  }

  lifecycle {
    precondition {
      condition     = var.env != "prod" || var.health_check_path != null
      error_message = "Production must define a health check path."
    }
  }

  tags = var.tags

  #checkov:skip=CKV_AZURE_222: Public front door by design. Compensating controls: HTTPS-only, TLS 1.2, FTP/SCM basic auth off. Prod: Front Door + access restrictions.
  #checkov:skip=CKV_AZURE_13: Sample app has no end users. Add Entra auth when user-facing.
  #checkov:skip=CKV_AZURE_17: Browser clients. Mutual TLS not applicable.
  #checkov:skip=CKV_AZURE_88: Stateless app, no persistent file share needed.
  #checkov:skip=CKV_AZURE_213: Infrastructure-only milestone (M3); no application deployed. Health check is enabled in M5 alongside the deployment smoke test. Guarded by precondition: prod requires a path.
  # ...
}

resource "azurerm_role_assignment" "kv_secrets_user" {
  scope                = var.key_vault_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_linux_web_app.this.identity[0].principal_id
}

output "app_id" {
  value = azurerm_linux_web_app.this.id
}

output "app_name" {
  value = azurerm_linux_web_app.this.name
}

output "default_hostname" {
  value = azurerm_linux_web_app.this.default_hostname
}

