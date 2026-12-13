data "azurerm_client_config" "current" {}

resource "random_string" "suffix" {
  length  = 4
  upper   = false
  special = false
}

locals {
  name_suffix = "${var.workload}-${var.env}-${var.region_code}"
  dns_zones = {
    sql = "privatelink.database.windows.net"
    kv  = "privatelink.vaultcore.azure.net"
  }
}

# --- Azure SQL ---
resource "azurerm_mssql_server" "this" {
  name                          = "sql-${local.name_suffix}-${random_string.suffix.result}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  version                       = "12.0"
  minimum_tls_version           = "1.2"
  public_network_access_enabled = false

  azuread_administrator {
    login_username              = var.entra_admin_login
    object_id                   = trimspace(var.entra_admin_object_id)
    azuread_authentication_only = true
  }

  tags = var.tags

  #checkov:skip=CKV2_AZURE_2: Deferred to the Defender for SQL work in Project 5. Tracking issue <link>.
  #checkov:skip=CKV_AZURE_23: Auditing to Log Analytics deferred to M6. Tracked in GitHub Issues.
  #checkov:skip=CKV_AZURE_24: Vulnerability assessment deferred to Project 5 (Defender). Tracked in GitHub Issues.
  # ...
}

resource "azurerm_mssql_database" "this" {
  name                        = "sqldb-${local.name_suffix}"
  server_id                   = azurerm_mssql_server.this.id
  sku_name                    = "GP_S_Gen5_1"
  min_capacity                = 0.5
  auto_pause_delay_in_minutes = 60
  max_size_gb                 = 2
  storage_account_type        = "Local"
  tags                        = var.tags

  #checkov:skip=CKV_AZURE_229: Zone redundancy costs more. Prod sets zone_redundant = true.
  #checkov:skip=CKV_AZURE_224: Ledger is for tamper-evidence use cases and is irreversible.
  # ...
}

# --- Key Vault (name max 24 chars: keep workload/env short) ---
resource "azurerm_key_vault" "this" {
  name                          = "kv-${local.name_suffix}-${random_string.suffix.result}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  sku_name                      = "standard"
  rbac_authorization_enabled    = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = 7
  public_network_access_enabled = false

  network_acls {
    default_action = "Deny"
    bypass         = "None"
  }

  tags = var.tags
}

# --- Private DNS ---
resource "azurerm_private_dns_zone" "this" {
  for_each            = local.dns_zones
  name                = each.value
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  for_each              = local.dns_zones
  name                  = "link-${each.key}-${local.name_suffix}"
  resource_group_name   = var.resource_group_name
  private_dns_zone_name = azurerm_private_dns_zone.this[each.key].name
  virtual_network_id    = var.vnet_id
  registration_enabled  = false
  tags                  = var.tags
}

# --- Private endpoints ---
resource "azurerm_private_endpoint" "sql" {
  name                = "pe-sql-${local.name_suffix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  subnet_id           = var.pe_subnet_id

  private_service_connection {
    name                           = "psc-sql"
    private_connection_resource_id = azurerm_mssql_server.this.id
    subresource_names              = ["sqlServer"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [azurerm_private_dns_zone.this["sql"].id]
  }

  tags = var.tags
}

resource "azurerm_private_endpoint" "kv" {
  name                = "pe-kv-${local.name_suffix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  subnet_id           = var.pe_subnet_id

  private_service_connection {
    name                           = "psc-kv"
    private_connection_resource_id = azurerm_key_vault.this.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [azurerm_private_dns_zone.this["kv"].id]
  }

  tags = var.tags
}

# --- Outputs (consumed by the app module in Stage 4) ---
output "sql_server_id" {
  value = azurerm_mssql_server.this.id
}

output "sql_server_fqdn" {
  value = azurerm_mssql_server.this.fully_qualified_domain_name
}

output "sql_database_name" {
  value = azurerm_mssql_database.this.name
}

output "key_vault_id" {
  value = azurerm_key_vault.this.id
}

output "key_vault_uri" {
  value = azurerm_key_vault.this.vault_uri
}