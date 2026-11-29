variable "name" {
  type = string
}

variable "runtime" {
  type = string
}

variable "gateway_id" {
  type = string
}

variable "root_resource_id" {
  type = string
}

variable "region" {
  type = string
}

variable "method" {
  type = string
}

variable "account" {
  type = string
}

variable "authorizer" {
  type = string
}

variable "control_domain" {
  type = string
}

variable "domains" {
  type = list(any)
}

variable "bucket" {
  type = string
}

variable "memory" {
  type    = number
  default = 128
}

variable "address_changed_topic_arn" {
  type        = string
  description = "ARN of the SNS topic for address change notifications to ECS containers."
}

variable "user_rules_topic_arn" {
  type        = string
  description = "ARN of the SNS topic for user-mail-rules change notifications to the imap tier."
}

variable "user_pool_id" {
  type        = string
  description = "ID of the Cognito user pool."
}

variable "alarm_on_latency" {
  type        = bool
  default     = false
  description = "Wire CloudWatch alarms on tail latency and errors for this endpoint. Set for the message-list endpoints whose latency tracks folder cardinality (large-mailbox hardening plan, Layer 4.3)."
}

variable "imap_pool_enabled" {
  type        = bool
  default     = false
  description = "Reuse authenticated IMAP sessions across warm invocations of this Lambda (large-mailbox hardening plan, Layer 1.5). Off by default; enable per-environment once validated."
}

variable "architecture" {
  type        = string
  default     = "arm64"
  description = "Lambda instruction set. The fleet is arm64; fetch_bimi overrides to x86_64 because its bundled resvg rasterizer has no prebuilt linux-aarch64 binary (see docs/0.9.x/bimi.md)."

  validation {
    condition     = contains(["arm64", "x86_64"], var.architecture)
    error_message = "architecture must be arm64 or x86_64."
  }
}
variable "subnet_ids" {
  type        = list(string)
  description = "Private subnet IDs for the function's vpc_config (private-IMAP replumb)."
}

variable "security_group_ids" {
  type        = list(string)
  description = "Security group IDs for the function's vpc_config (the app module's shared Lambda group)."
}

variable "imap_internal_host" {
  type        = string
  description = "Cloud Map DNS name of the imap task. When set, imap_session dials it on 143 + STARTTLS instead of the public IMAPS listener."
}

variable "smtp_internal_host" {
  type        = string
  description = "Cloud Map DNS name of the smtp-out task. When set, smtp_session dials it on 465 instead of the public submission listener."
}

variable "deletes_cache_objects" {
  type        = bool
  default     = false
  description = "Grant s3:DeleteObject on the raw-message cache bucket. Set for the endpoints that retire a cached body once its message is gone: send (discarding a superseded draft), save_draft, purge_messages and empty_trash."
}

variable "rss_access" {
  type        = bool
  default     = false
  description = "Grant this endpoint the RSS reader's tables and indexes, the rss-cache bucket's items/ prefix, and SendMessage on the fetch queue (docs/1.x/rss-implementation-plan.md, phase 3). Set for the rss_* endpoints only."
}

variable "rss_fetch_queue_arn" {
  type        = string
  default     = ""
  description = "ARN of cabal-rss-fetch-queue; used only when rss_access is set."
}

variable "rss_fetch_queue_url" {
  type        = string
  default     = ""
  description = "URL of cabal-rss-fetch-queue, exported to the function as RSS_FETCH_QUEUE_URL when rss_access is set."
}

variable "rss_cache_bucket" {
  type        = string
  default     = ""
  description = "Name of the rss-cache bucket; used only when rss_access is set."
}

variable "agent_grants_access" {
  type        = bool
  default     = false
  description = "Grant this endpoint GetItem/PutItem/Query/UpdateItem on cabal-agent-grants and its user-index (docs/1.x/agent-mail-access-plan.md, Phase A). Set for the *_agent_grant(s) endpoints only."
}

variable "agent_access_table_access" {
  type        = bool
  default     = false
  description = "Grant this endpoint GetItem/PutItem/Query/UpdateItem on cabal-agent-access (docs/1.x/agent-access-settings-plan.md). Set for the agent access settings endpoints only."
}
