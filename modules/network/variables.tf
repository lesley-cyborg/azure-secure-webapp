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

variable "vnet_cidr" {
  type        = string
  description = "Address space for the VNet, e.g. 10.10.0.0/16"

  validation {
    condition     = can(cidrhost(var.vnet_cidr, 0))
    error_message = "vnet_cidr must be a valid CIDR block, e.g. 10.10.0.0/16."
  }
}

variable "tags" {
  type = map(string)
}