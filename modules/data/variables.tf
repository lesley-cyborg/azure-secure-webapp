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

variable "vnet_id" {
  type = string
}

variable "pe_subnet_id" {
  type = string
}

variable "entra_admin_login" {
  type        = string
  description = "UPN of the Entra identity that administers SQL"
}

variable "entra_admin_object_id" { type = string }

variable "tags" {
  type = map(string)
}