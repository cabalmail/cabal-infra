/**
* Pre-token-generation Cognito trigger that gates tokens on MFA
* enrollment (identity plan Phase 1; extended to all human users
* 2026-07). Two independently-flagged, audit-by-default gates:
* var.enforce_admin_mfa for admin-group members and
* var.enforce_user_mfa for everyone else (with a grace window from
* account creation so new signups can enroll first). In audit mode
* un-enrolled users are only logged ("would_block" lines in the
* Lambda's log group). Flip a gate to enforce ONLY after its
* population has enrolled TOTP: enrollment needs a signed-in session,
* so an enforced un-enrolled user cannot sign in to enroll and
* requires operator intervention.
*
* The same trigger also carries the agent access gate (PR 4 of
* docs/1.x/agent-access-settings-plan.md): a sign-in or refresh through
* cabal_mcp_client, the claude.ai connector, is refused while the user's
* agent access switch in cabal-agent-access is off. It enforces unless
* var.enforce_agent_access_toggle is false, matching the /mcp authorizer.
*
* Bootstrap mirrors check_invite.tf: a placeholder zip is self-seeded on
* first apply so Terraform does not chicken-and-egg against app.yml, and
* the placeholder is a pure pass-through (tokens flow untouched until
* the real code ships out-of-band).
*/

locals {
  # SSM parameter carrying the enrollment client's id. A literal shared
  # by the parameter and the trigger's environment: the trigger cannot
  # reference the client resource directly (pool -> trigger -> client ->
  # pool would be a Terraform cycle), so it resolves the id at runtime.
  mfa_enroll_client_param = "/cabal/mfa_enroll_client_id"

  # The claude.ai connector's client id, for the agent access gate; same
  # cycle as above (cabal_mcp_client is in main.tf).
  mcp_client_param = "/cabal/mcp_client_id"
}

# Self-service escape hatch for the gates above: a dedicated app client
# for the web app's locked-out TOTP setup flow. The trigger passes
# sign-ins through this client only for users with NO MFA factor; the
# short-lived tokens exist to carry AssociateSoftwareToken /
# VerifySoftwareToken / SetUserMFAPreference. Enrolled users still get
# Cognito's own TOTP challenge on this client (per-user preference, not
# per-client), so it cannot sidestep an existing second factor.
resource "aws_cognito_user_pool_client" "mfa_enroll" {
  name                = "cabal_mfa_enroll_client"
  user_pool_id        = aws_cognito_user_pool.users.id
  explicit_auth_flows = ["USER_PASSWORD_AUTH"]

  # The enrollment flow writes no attributes; the shared list (main.tf)
  # keeps this client from granting more than cabal_admin_client does.
  write_attributes = local.user_write_attributes

  access_token_validity  = 5
  id_token_validity      = 5
  refresh_token_validity = 60 # Cognito's floor
  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "minutes"
  }

  enable_token_revocation = true
}

resource "aws_ssm_parameter" "mfa_enroll_client_id" {
  #checkov:skip=CKV2_AWS_34: an app client id is public configuration (it ships in config.js), not a secret; plaintext String is deliberate
  name        = local.mfa_enroll_client_param
  description = "App client id the require_admin_mfa trigger passes for self-service TOTP enrollment"
  type        = "String"
  value       = aws_cognito_user_pool_client.mfa_enroll.id
}

resource "aws_ssm_parameter" "mcp_client_id" {
  #checkov:skip=CKV2_AWS_34: an app client id is public configuration (OAuth discovery and config.json carry it), not a secret; plaintext String is deliberate
  name        = local.mcp_client_param
  description = "App client id of cabal_mcp_client, which the require_admin_mfa trigger gates on agent access"
  type        = "String"
  value       = aws_cognito_user_pool_client.mcp.id
}

data "archive_file" "require_admin_mfa_placeholder" {
  type        = "zip"
  output_path = "${path.module}/.terraform/require_admin_mfa_placeholder.zip"
  source {
    content  = "def handler(event, _context):\n    return event\n"
    filename = "function.py"
  }
}

resource "aws_s3_object" "require_admin_mfa_zip" {
  bucket = var.bucket
  key    = "lambda/require_admin_mfa.zip"
  source = data.archive_file.require_admin_mfa_placeholder.output_path
  etag   = data.archive_file.require_admin_mfa_placeholder.output_md5

  lifecycle {
    ignore_changes = [source, etag, content, content_base64, source_hash, metadata]
  }
}

resource "aws_s3_object" "require_admin_mfa_hash" {
  bucket       = var.bucket
  key          = "/lambda/require_admin_mfa.zip.base64sha256"
  content      = data.archive_file.require_admin_mfa_placeholder.output_base64sha256
  content_type = "text/plain"

  lifecycle {
    ignore_changes = [content, etag, source, source_hash]
  }
}

resource "aws_iam_role" "require_admin_mfa" {
  name               = "require_admin_mfa"
  assume_role_policy = <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Action": "sts:AssumeRole",
      "Principal": {
        "Service": "lambda.amazonaws.com"
      },
      "Effect": "Allow",
      "Sid": ""
    }
  ]
}
EOF
}

resource "aws_iam_role_policy" "require_admin_mfa" {
  name = "require_admin_mfa_policy"
  role = aws_iam_role.require_admin_mfa.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Reads UserMFASettingList for admin-group members only. Scoped
        # to this pool's ARN, matching the assign_osid narrowing.
        Effect   = "Allow"
        Action   = "cognito-idp:AdminGetUser"
        Resource = aws_cognito_user_pool.users.arn
      },
      {
        # Runtime lookup of the enrollment and claude.ai connector client
        # ids (cycle note on the locals block above).
        Effect = "Allow"
        Action = "ssm:GetParameter"
        Resource = [
          "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.mfa_enroll_client_param}",
          "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.mcp_client_param}",
        ]
      },
      {
        # The agent access gate reads one item: the user's settings row.
        Effect   = "Allow"
        Action   = "dynamodb:GetItem"
        Resource = "arn:aws:dynamodb:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:table/cabal-agent-access"
      },
      {
        # Bare group ARN, no ":*" suffix: the log-group resource grammar
        # has no trailing segment (see counter.tf).
        Effect   = "Allow"
        Action   = "logs:CreateLogGroup"
        Resource = "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/lambda/require_admin_mfa"
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = [
          # iam-wildcard-ok: log-stream names are runtime-generated; the
          # group segment is pinned, the stream segment cannot be.
          "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/lambda/require_admin_mfa:${local.wildcard}",
        ]
      },
    ]
  })
}

resource "aws_cloudwatch_log_group" "require_admin_mfa" {
  name              = "/aws/lambda/require_admin_mfa"
  retention_in_days = 365
}

#tfsec:ignore:aws-lambda-enable-tracing
resource "aws_lambda_function" "require_admin_mfa" {
  # Same posture as push_dispatch / push_token_gc:
  #checkov:skip=CKV_AWS_115: sign-in-rate Cognito trigger; a per-function reserve could throttle token issuance while starving the shared pool
  #checkov:skip=CKV_AWS_116: Cognito invokes its triggers synchronously; DLQs apply only to async invocation, so there is nothing to queue
  #checkov:skip=CKV_AWS_117: touches only the cognito-idp API; a VPC placement would add a NAT dependency for zero data-plane gain
  #checkov:skip=CKV_AWS_272: code-signing is not part of this repo's Lambda supply chain (zips are hash-pinned at build; see build-counter.sh)
  #checkov:skip=CKV_AWS_50: X-Ray tracing is not used anywhere in this stack (see the tfsec ignore above)
  s3_bucket        = aws_s3_object.require_admin_mfa_zip.bucket
  s3_key           = aws_s3_object.require_admin_mfa_zip.key
  source_code_hash = data.archive_file.require_admin_mfa_placeholder.output_base64sha256
  function_name    = "require_admin_mfa"
  role             = aws_iam_role.require_admin_mfa.arn
  handler          = "function.handler"
  runtime          = "python3.13"
  architectures    = ["arm64"]
  # Cognito gives Lambda triggers 5 seconds; a longer timeout here would
  # only delay the retry Cognito performs anyway.
  timeout = 5

  depends_on = [
    aws_cloudwatch_log_group.require_admin_mfa,
    aws_s3_object.require_admin_mfa_zip,
  ]

  environment {
    variables = {
      ENFORCE_ADMIN_MFA = var.enforce_admin_mfa ? "true" : "false"
      ENFORCE_USER_MFA  = var.enforce_user_mfa ? "true" : "false"
      # Service and machine accounts that authenticate with a password
      # and can never enroll an authenticator. Verified against six
      # weeks of prod auth events (2026-07-23):
      # - master: SMTP submission identity for /send; authenticates on
      #   every outbound message.
      # - dmarc:  report-ingest mailbox (dmarc_user.tf); never signs in
      #   today, exempted defensively.
      # - ci-probe: post-deploy mail probe (ci_probe_user.tf); signs in
      #   from a GitHub runner with the SSM-stored password on every
      #   mail-tier or API deploy. Added 2026-09-28 (#1739): it was
      #   minted without an entry here and passed only for its 48-hour
      #   grace window, then failed every probe in both envs.
      # A short-lived App Store review demo account ("apple") was also a
      # candidate; it is deleted. Re-add a demo account here for the
      # duration of any future App Review cycle - reviewers need static
      # credentials and their sign-ins score high-risk.
      # Every aws_cognito_user Terraform declares belongs on this list -
      # they are all machine accounts, and none can enroll. The
      # invariant is pinned by
      # lambda/api/_shared/tests/test_mfa_exempt_service_users.py,
      # because the users are declared in the app module and the list
      # lives here, which is what let ci-probe slip through review.
      EXEMPT_USERS = "master,dmarc,ci-probe"
      # A new signup gets this long to sign in and enroll via the
      # Security page before the user gate applies to them.
      GRACE_HOURS = "48"
      # Where to find the enrollment client's id at runtime (cycle note
      # on the locals block above). Unset or unreadable disables the
      # escape hatch; blocked sign-ins then behave as before.
      MFA_ENROLL_CLIENT_PARAM = local.mfa_enroll_client_param
      # The agent access gate: which client it applies to (cycle note on
      # the locals block above), where the switch lives, and whether it
      # refuses ("false" is audit mode, as on authorize_agent).
      MCP_CLIENT_PARAM            = local.mcp_client_param
      AGENT_ACCESS_TABLE          = "cabal-agent-access"
      ENFORCE_AGENT_ACCESS_TOGGLE = var.enforce_agent_access_toggle ? "true" : "false"
    }
  }

  # Matches the assign_osid pattern: out-of-band Lambda deploys mutate
  # code via aws lambda update-function-code; ignore those attributes
  # so a topology-only Terraform apply does not roll the update back.
  lifecycle {
    ignore_changes = [s3_key, s3_object_version, source_code_hash]
  }
}

resource "aws_lambda_permission" "allow_cognito_require_admin_mfa" {
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.require_admin_mfa.function_name
  principal     = "cognito-idp.amazonaws.com"
  source_arn    = aws_cognito_user_pool.users.arn
}
