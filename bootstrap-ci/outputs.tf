output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "deploy_client_ids" {
  value = { for e in local.envs : e => azurerm_user_assigned_identity.deploy[e].client_id }
}

output "state_storage_account" {
  value = var.state_storage_account_name
}

output "plan_client_id" {
  value = azurerm_user_assigned_identity.plan.client_id
}