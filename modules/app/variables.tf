variable "workload" {
  type = string
}

variable "env" {
  type = string
}

variable "region_code" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "app_subnet_id" {
  type = string
}

variable "key_vault_id" {
  type = string
}

variable "key_vault_uri" {
  type = string
}

variable "sql_server_fqdn" {
  type = string
}

variable "sku_name" {
  type    = string
  default = "B1"
}

variable "tags" {
  type = map(string)
}

variable "enable_diag" {
  type    = bool
  default = false
}

variable "health_check_path" {
  type        = string
  default     = null
  description = "HTTP path App Service probes. Null until an application is deployed (M5)."
}