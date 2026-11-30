output "user_pool_id" {
  value       = aws_cognito_user_pool.users.id
  description = "ID of the Cognito user pool"
}

output "user_pool_arn" {
  value       = aws_cognito_user_pool.users.arn
  description = "ARN of the Cognito user pool"
}

output "user_pool_client_id" {
  value       = aws_cognito_user_pool_client.users.id
  description = "ID for the client application of the Cognito user pool"
}

output "mfa_enroll_client_id" {
  value       = aws_cognito_user_pool_client.mfa_enroll.id
  description = "ID of the app client used by the locked-out MFA setup flow"
}

output "admin_group_name" {
  value       = aws_cognito_user_group.admin.name
  description = "Name of the Cognito admin group"
}

output "sms_phone_number" {
  value       = var.ten_dlc_campaign_registration_id != "" ? aws_pinpointsmsvoicev2_phone_number.ten_dlc[0].phone_number : ""
  description = "AWS End User Messaging 10DLC phone number for SMS verification. Empty string when no campaign registration id is set."
}

output "user_pool_domain" {
  value       = aws_cognito_user_pool_domain.users.domain
  description = "Hosted-UI domain prefix for the Cognito user pool."
}

output "extension_client_id" {
  value       = aws_cognito_user_pool_client.extension.id
  description = "ID of the browser extension's public OAuth (PKCE) app client"
}

output "invitation_required" {
  value       = var.invitation_code != ""
  description = "True when the check_invite pre-signup Lambda enforces an invitation code. Consumed by the app module so the React signup form can hide the field when no code is configured."
}

output "sms_enabled" {
  value       = local.sms_enabled
  description = "True when a 10DLC campaign registration id is configured and the pool is wired for SMS-based phone verification. Consumed by the app module so /config.js can tell clients to hide the phone-number field and consent checkbox when off. See docs/sms-10dlc.md."
}

output "mcp_client_id" {
  value       = aws_cognito_user_pool_client.mcp.id
  description = "ID of the public OAuth (PKCE) app client claude.ai's custom connector signs in with for the MCP server"
}

# Both scope strings are built from locals rather than read back from
# aws_cognito_resource_server.mcp.scope_identifiers: that attribute is unknown
# at plan time whenever the resource server changes, and an unknown value in a
# Lambda's environment block makes the AWS provider drop the whole block from
# the plan (the authorizer's MCP_OAUTH_* settings were once silently left
# unapplied that way, by an unknown client ID).
#
# The two are one object, passed as one module argument, on purpose: a second
# pool-to-app argument changed checkov's graph rendering enough that it stopped
# resolving var.sinkhole in the ecs module and reported a phantom
# CKV_AWS_382 on the count-gated sinkhole egress rule (terraform/infra/
# BASELINE.md, "OAC migration").
output "mcp_scopes" {
  value = {
    read  = "${local.mcp_resource_server_identifier}/${local.mcp_read_scope_name}"
    flag  = "${local.mcp_resource_server_identifier}/${local.mcp_flag_scope_name}"
    write = "${local.mcp_resource_server_identifier}/${local.mcp_write_scope_name}"
  }
  description = "The full MCP scope strings (resource-server identifier/scope): read, which every MCP access token must carry; flag, which beside it lets the token add the user's custom flags; and write, which beside both lets it mark mail read or unread and move it between allowed folders"
}
