locals {
  name_suffix = "${var.workload}-${var.env}-${var.region_code}"
  app_cidr    = cidrsubnet(var.vnet_cidr, 8, 1)
  pe_cidr     = cidrsubnet(var.vnet_cidr, 8, 2)
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.name_suffix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  address_space       = [var.vnet_cidr]
  tags                = var.tags
}

# --- Subnets (separate resources, as learned in Lab 0) ---
resource "azurerm_subnet" "app" {
  name                 = "snet-app"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [local.app_cidr]

  delegation {
    name = "appservice"
    service_delegation {
      name    = "Microsoft.Web/serverFarms"
      actions = ["Microsoft.Network/virtualNetworks/subnets/action"]
    }
  }
}

resource "azurerm_subnet" "pe" {
  name                              = "snet-pe"
  resource_group_name               = var.resource_group_name
  virtual_network_name              = azurerm_virtual_network.this.name
  address_prefixes                  = [local.pe_cidr]
  private_endpoint_network_policies = "Enabled"
  default_outbound_access_enabled   = false
}

# --- NSG: app tier ---
resource "azurerm_network_security_group" "app" {
  name                = "nsg-${local.name_suffix}-app"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  # Azure DNS must stay reachable or private endpoint names won't resolve
  security_rule {
    name                       = "allow-azure-dns"
    priority                   = 100
    direction                  = "Outbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "53"
    source_address_prefix      = local.app_cidr
    destination_address_prefix = "168.63.129.16"
  }

  security_rule {
    name                       = "allow-data-tier"
    priority                   = 110
    direction                  = "Outbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["1433", "443"]
    source_address_prefix      = local.app_cidr
    destination_address_prefix = local.pe_cidr
  }

  security_rule {
    name                       = "deny-other-vnet-outbound"
    priority                   = 4000
    direction                  = "Outbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "VirtualNetwork"
  }
}

# --- NSG: private endpoint subnet ---
resource "azurerm_network_security_group" "pe" {
  name                = "nsg-${local.name_suffix}-pe"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  security_rule {
    name                       = "allow-app-tier"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["1433", "443"]
    source_address_prefix      = local.app_cidr
    destination_address_prefix = local.pe_cidr
  }

  security_rule {
    name                       = "deny-all-inbound"
    priority                   = 4000
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "app" {
  subnet_id                 = azurerm_subnet.app.id
  network_security_group_id = azurerm_network_security_group.app.id
}

resource "azurerm_subnet_network_security_group_association" "pe" {
  subnet_id                 = azurerm_subnet.pe.id
  network_security_group_id = azurerm_network_security_group.pe.id
}

# --- Outputs (consumed by the data and app modules later) ---
output "vnet_id" {
  value = azurerm_virtual_network.this.id
}

output "vnet_name" {
  value = azurerm_virtual_network.this.name
}

output "app_subnet_id" {
  value = azurerm_subnet.app.id
}

output "pe_subnet_id" {
  value = azurerm_subnet.pe.id
}