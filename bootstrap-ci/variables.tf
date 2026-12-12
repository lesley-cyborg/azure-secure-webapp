variable "subscription_id" {
  type = string
}

variable "workload" {
  type    = string
  default = "portal"
}

variable "region_code" {
  type    = string
  default = "san"
}

variable "location" {
  type    = string
  default = "southafricanorth"
}

variable "github_owner" {
  type = string
}

variable "github_owner_id" {
  type = string
}

variable "github_repo" {
  type    = string
  default = "azure-secure-webapp"
}

variable "github_repo_id" {
  type = string
}

variable "state_resource_group_name" {
  type = string
}

variable "state_storage_account_name" {
  type = string
}

variable "github_owner_id" { type = string }
variable "github_repo_id"  { type = string }