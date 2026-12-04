variable "environment" {
  type        = string
  description = "A name for your environment such as 'production' or 'staging'."
}

variable "aws_region" {
  type        = string
  description = "AWS region in which to provision primary infrastructure. Default us-west-1."
  default     = "us-west-1"
  validation {
    condition     = can(regex("^[[:alpha:]]{2}-(central|(north|south)?(east|west))-[[:digit:]]$", var.aws_region))
    error_message = "The aws_region does not appear to be a valid AWS region string."
  }
}

variable "prod" {
  type        = bool
  description = "Whether to use the production Let's Encrypt service. Default false."
  default     = false
}

variable "dnssec_enabled" {
  type        = bool
  description = "Whether to create per-zone KSKs and enable DNSSEC signing on the mail-domain zones. Enabling signing is safe on its own; the chain of trust only forms when the operator publishes each zone's DS record at its registrar afterwards (sign first, DS second - see docs/dnssec.md). Default false."
  default     = false
}

variable "dr_region" {
  type        = string
  description = "AWS region for the disaster-recovery copy of AWS Backup recovery points. Must differ from aws_region. Only consulted when var.backup is true. Default us-west-2."
  default     = "us-west-2"
  validation {
    condition     = can(regex("^[[:alpha:]]{2}-(central|(north|south)?(east|west))-[[:digit:]]$", var.dr_region))
    error_message = "The dr_region does not appear to be a valid AWS region string."
  }
  validation {
    condition     = var.dr_region != var.aws_region
    error_message = "The dr_region must differ from aws_region; a same-region backup copy defeats the purpose of the DR vault."
  }
}

variable "email" {
  type        = string
  description = "Email for the CSR."
}

variable "availability_zones" {
  type        = list(string)
  description = "List of availability zones to use for the primary region."
  default = [
    "us-west-1a"
  ]
  validation {
    condition = alltrue([
      for str in var.availability_zones : can(regex("^[[:alpha:]]{2}-(central|(north|south)?(east|west))-[[:digit:]][[:alpha:]]$", str))
    ])
    error_message = "One or more of the availability_zones do not appear to be valid AWS availability strings."
  }
}

variable "cidr_block" {
  type        = string
  description = "CIDR block for the VPC in the primary region."
  validation {
    condition     = can(cidrnetmask(var.cidr_block))
    error_message = "The cidr_block does not appear to be a valid CIDR."
  }
}

variable "repo" {
  type        = string
  description = "This repository. Used for resource tagging."
  default     = "https://github.com/ccarr-cabal/cabal-infra/tree/main"
}

variable "control_domain" {
  type        = string
  description = "The domain used for naming your email infrastructure. E.g., if you want to host imap.example.com and smtp-out.example.com, then this would be 'example.com'. It may also be listed in mail_domains to host email addresses on its subdomains, in which case its bootstrap zone is reused rather than duplicated; its apex is never addressable."
  validation {
    condition     = can(regex("^(([[:alpha:]]|-|_|[[:digit:]])+\\.)+[[:alpha:]]+$", var.control_domain))
    error_message = "The control_domain does not appear to be a valid domain name."
  }
}

variable "mail_domains" {
  type        = list(string)
  description = "List of domains from which you want to send mail, and to which you want to allow mail to be sent. Must have at least one."
  validation {
    condition = alltrue([
      for str in var.mail_domains : can(regex("^(([[:alpha:]]|-|_|[[:digit:]])+\\.)+[[:alpha:]]+$", str))
    ])
    error_message = "One or more of the mail_domains does not appear to be a valid domain name."
  }
  validation {
    condition     = length(var.mail_domains) > 0
    error_message = "You must have at least one mail_domain."
  }
}

variable "backup" {
  type        = bool
  description = "Whether to create backups of critical data. Defaults to the prod setting. Defaults to false."
  default     = false
}

variable "monitoring" {
  type        = bool
  description = "Whether to deploy the monitoring & alerting stack (Uptime Kuma, self-hosted ntfy, alert_sink Lambda). Defaults to false."
  default     = false
  validation {
    condition     = !var.monitoring || length(var.availability_zones) >= 2
    error_message = "var.monitoring requires at least two availability_zones. The monitoring stack provisions a public ALB, which AWS requires to span >= 2 AZs. See docs/monitoring.md."
  }
}

variable "imap_pool_enabled" {
  type        = bool
  description = "Reuse authenticated IMAP sessions across warm API-Lambda invocations instead of a fresh LOGIN/LOGOUT per request (large-mailbox hardening plan, Layer 1.5). Sets IMAP_POOL_ENABLED on the API Lambdas. Defaults to false; enable per-environment via TF_VAR_IMAP_POOL_ENABLED once validated."
  default     = false
}

# Feature flag for the SMTP sinkhole test fixture. See
# docs/0.9.x/sinkhole-test-harness-plan.md. The ECR repo is created
# regardless so images can be pre-built; only the ECS tier (task def,
# service, Cloud Map, SSM parameter) and the smtp-out mailertable line
# are gated on this flag. The sinkhole task definition carries a
# precondition that refuses to plan when var.environment == "prod",
# so an accidental TF_VAR_SINKHOLE=true on prod fails at plan time.
variable "sinkhole" {
  type        = bool
  description = "Whether to deploy the SMTP sinkhole test fixture (tiny configurable SMTP listener used to produce on-demand deferred-retry responses for queue-persistence and DSN testing). Permanent in dev and stage; refused in prod by a Terraform precondition. Defaults to false."
  default     = false
  validation {
    condition     = !(var.sinkhole && var.environment == "prod")
    error_message = "var.sinkhole must never be true in prod. See docs/0.9.x/sinkhole-test-harness-plan.md."
  }
}

variable "healthchecks_registration_open" {
  type        = bool
  description = "Whether the Healthchecks signup form is open. Set to true at bootstrap so the operator can sign up the first user via the magic-link flow, then flip back to false. Has no effect when var.monitoring is false (no Healthchecks task is deployed)."
  default     = false
}

variable "quiesced" {
  type        = bool
  description = "When true, scale all running compute (ECS service desired counts, the ECS-instance ASG, and NAT instances) to zero to save cost. State-bearing resources (DynamoDB, EFS, S3, Cognito, Route 53, ACM, NLB) are unaffected. Intended for non-prod environments only; the quiesce workflow refuses to run against prod."
  default     = false
}

# NAT egress mode. Both modes are first-class and reuse the same EIPs, so
# smtp.<control-domain>, SPF, and the port-25 allow-list are identical either
# way. Instances are the cheap small-scale default; a gateway is the managed
# option and also the bootstrap path for a new instance-mode environment
# (which has no custom NAT AMI to launch from yet). See docs/nat.md.
variable "use_nat_instance" {
  type        = bool
  description = "When true (the default), private-subnet egress runs through EC2 NAT instances launched from the Image Builder-baked AL2023 AMI; requires that pipeline to have produced at least one AMI (the data.aws_ami lookup hard-errors on an empty result). When false, egress runs through AWS-managed NAT Gateways, which need no AMI."
  default     = true
}

variable "build_nat_ami" {
  type        = bool
  description = "Whether to provision the EC2 Image Builder pipeline that bakes the custom AL2023 NAT AMI. Independent of use_nat_instance so the AMI can be built while bootstrapping through a NAT Gateway. Set false only in a pure-gateway environment that will never run NAT instances."
  default     = true
}

# Populated by .github/scripts/record-lambda-hashes.sh at CI time and
# fed into terraform plan/apply as -var-file=.terraform/lambda-pinned.tfvars.
# See phase 2 of docs/0.9.x/build-deploy-simplification-plan.md. Reserved
# for phase 3 wiring; not consumed by Lambda resources yet, so the
# default {} keeps local plans (and the steady-state CI flow) working.
# tflint-ignore: terraform_unused_declarations # reserved for phase-3 Lambda-deploy wiring (see comment above); intentionally unused for now
variable "lambda_pinned_hashes" {
  type        = map(string)
  description = "Map of Lambda function name to currently-deployed CodeSha256, recorded from AWS at CI time so a topology-only Terraform apply can plan against running code identities once phase 3 introduces out-of-band Lambda deploys."
  default     = {}
}

variable "ten_dlc_campaign_registration_id" {
  type        = string
  description = "Registration id (registration-...) of this account's APPROVED 10DLC campaign in AWS End User Messaging. When set, a 10DLC phone number is provisioned against that campaign for Cognito SMS via SNS. Empty string skips the number, and Cognito's sms_configuration block falls through to the shared AWS SMS pool (which is sandboxed without registration)."
  default     = ""
}

variable "invitation_code" {
  type        = string
  description = "Shared secret that new users must supply on the signup form. Surfaced to the check_invite pre-signup Lambda as the INVITATION_CODE env var. Empty string disables the check and allows all signups."
  sensitive   = true
  default     = ""
}

variable "deploy_role_arn" {
  type        = string
  description = "ARN of the CI/CD deploy role (GitHub Actions OIDC, vars.AWS_DEPLOY_ROLE_ARN). It is granted pull on the ECR repositories so the deploy and nightly image-scan workflows are not locked out by the Phase 5 pull-restriction policy. Defaults to empty so terraform validate and destroy_terraform.yml (which omit it) still parse; a real apply sets it from CI, and an empty value only drops the CI grant from the ECR allow lists."
  default     = ""
}

variable "enforce_admin_mfa" {
  type        = bool
  description = "Enforce MFA enrollment for admin-group sign-ins via the require_admin_mfa pre-token-generation trigger. Defaults to false (audit mode: un-enrolled admins are logged, not blocked). Enable per-environment via TF_VAR_ENFORCE_ADMIN_MFA once every admin has enrolled TOTP."
  default     = false
}

variable "enforce_user_mfa" {
  type        = bool
  description = "Enforce MFA enrollment for all non-exempt, non-admin sign-ins via the require_admin_mfa pre-token-generation trigger (admins are governed by enforce_admin_mfa). Defaults to false (audit mode). Enable per-environment via TF_VAR_ENFORCE_USER_MFA once the user population has enrolled TOTP."
  default     = false
}

variable "threat_protection_enforced" {
  type        = bool
  description = "Run Cognito threat protection in ENFORCED mode (risky sign-ins MFA-challenged or blocked) instead of AUDIT (score and log only). Identity plan Phase 2.5. Defaults to false; promote per-environment via TF_VAR_THREAT_PROTECTION_ENFORCED after the AccountTakeoverRisk metrics soak clean and TOTP enrollment is in place."
  default     = false
}

variable "extension_redirect_uris" {
  type        = list(string)
  description = "OAuth callback URLs for the browser extension's Cognito app client (e.g. https://<extension-id>.chromiumapp.org/ for Chrome). The store-assigned extension IDs only exist after first store upload, so this defaults empty and the client carries a loopback placeholder until then. Wire per environment once the IDs exist; see docs/1.x/browser-extension-plan.md."
  default     = []
}

variable "apple_team_id" {
  type        = string
  description = "Apple Developer team ID (10 characters) of the account that signs the Apple clients. When set, the admin origin publishes /.well-known/apple-app-site-association naming the iOS and macOS apps, which lets Password AutoFill and third-party password managers match the native sign-in form to the login saved for the web app. Empty (default) publishes nothing. Pair with the webcredentials entitlement the Apple build bakes from TF_VAR_CONTROL_DOMAIN; see docs/password-autofill.md."
  default     = ""
}

variable "android_signing_cert_fingerprints" {
  type        = list(string)
  description = "SHA-256 fingerprints (colon-separated hex, as Play Console's App signing page prints them) of the certificates the Android client is signed with. When non-empty, the admin origin publishes /.well-known/assetlinks.json granting the app the get_login_creds relation so password managers link it to the web app's saved login without asking. Empty (default) publishes nothing. See docs/password-autofill.md."
  default     = []
}

variable "operator_name" {
  type        = string
  description = "The operator's legal name, from the OPERATOR_NAME GitHub variable (infra.yml passes it as TF_VAR_operator_name). Published in /config.js and /config.json so the native apps' SMS consent text names the same brand as the webmail's and the front-door legal pages (docs/sms-10dlc.md). Empty leaves the consent text naming Cabalmail alone."
  default     = ""
}

variable "enforce_agent_access_toggle" {
  type        = bool
  description = "Refuse /mcp requests from users whose agent access switch is off, in the authorize_agent Lambda authorizer (docs/1.x/agent-access-settings-plan.md). A user who has never set the switch has it off, and a failed read of the switch is refused too. Defaults to true. Set TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE to false to put an environment back in audit mode, where such requests are logged as would_block and admitted."
  default     = true
}
