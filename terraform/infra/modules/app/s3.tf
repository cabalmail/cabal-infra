# Runtime configuration for React app.
#
# cache_control = "no-cache" makes browsers and CloudFront revalidate every
# request against the origin (ETag match returns 304 with no body), so a
# Terraform-only change to Cognito/API values reaches clients on next page
# load without a CloudFront invalidation. CloudFront honors the origin's
# Cache-Control over its default_ttl.
resource "aws_s3_object" "website_config" {
  bucket        = var.bucket
  key           = "/config.js"
  content_type  = "text/javascript"
  cache_control = "no-cache"
  content = templatefile("${path.module}/templates/config.js.tftpl", {
    pool_id             = var.user_pool_id,
    pool_client_id      = var.user_pool_client_id,
    enroll_client_id    = var.mfa_enroll_client_id,
    extension_client_id = var.extension_client_id,
    hosted_ui_domain    = var.user_pool_domain,
    region              = var.region,
    invoke_url          = "https://${aws_api_gateway_rest_api.gateway.id}.execute-api.${var.region}.amazonaws.com/${var.stage_name}",
    domains             = var.domains,
    control_domain      = var.control_domain,
    invitation_required = var.invitation_required,
    sms_enabled         = var.sms_enabled,
    monitoring          = var.monitoring,
    operator_name       = var.operator_name,
    mcp_client_id       = var.mcp_client_id
  })
  etag = md5(templatefile("${path.module}/templates/config.js.tftpl", {
    pool_id             = var.user_pool_id,
    pool_client_id      = var.user_pool_client_id,
    enroll_client_id    = var.mfa_enroll_client_id,
    extension_client_id = var.extension_client_id,
    hosted_ui_domain    = var.user_pool_domain,
    region              = var.region,
    invoke_url          = "https://${aws_api_gateway_rest_api.gateway.id}.execute-api.${var.region}.amazonaws.com/${var.stage_name}",
    domains             = var.domains,
    control_domain      = var.control_domain,
    invitation_required = var.invitation_required,
    sms_enabled         = var.sms_enabled,
    monitoring          = var.monitoring,
    operator_name       = var.operator_name,
    mcp_client_id       = var.mcp_client_id
    })
  )
}

# Runtime configuration for the Apple client.
#
# The Apple client cannot execute `config.js`, so we emit a sibling JSON
# object with the same shape. The underlying template already produces
# valid JSON, so it is reused verbatim. See docs/0.6.0/ios-client-plan.md.
resource "aws_s3_object" "website_config_json" {
  bucket        = var.bucket
  key           = "/config.json"
  content_type  = "application/json"
  cache_control = "no-cache"
  content = templatefile("${path.module}/templates/config.js.tftpl", {
    pool_id             = var.user_pool_id,
    pool_client_id      = var.user_pool_client_id,
    enroll_client_id    = var.mfa_enroll_client_id,
    extension_client_id = var.extension_client_id,
    hosted_ui_domain    = var.user_pool_domain,
    region              = var.region,
    invoke_url          = "https://${aws_api_gateway_rest_api.gateway.id}.execute-api.${var.region}.amazonaws.com/${var.stage_name}",
    domains             = var.domains,
    control_domain      = var.control_domain,
    invitation_required = var.invitation_required,
    sms_enabled         = var.sms_enabled,
    monitoring          = var.monitoring,
    operator_name       = var.operator_name,
    mcp_client_id       = var.mcp_client_id
  })
  etag = md5(templatefile("${path.module}/templates/config.js.tftpl", {
    pool_id             = var.user_pool_id,
    pool_client_id      = var.user_pool_client_id,
    enroll_client_id    = var.mfa_enroll_client_id,
    extension_client_id = var.extension_client_id,
    hosted_ui_domain    = var.user_pool_domain,
    region              = var.region,
    invoke_url          = "https://${aws_api_gateway_rest_api.gateway.id}.execute-api.${var.region}.amazonaws.com/${var.stage_name}",
    domains             = var.domains,
    control_domain      = var.control_domain,
    invitation_required = var.invitation_required,
    sms_enabled         = var.sms_enabled,
    monitoring          = var.monitoring,
    operator_name       = var.operator_name,
    mcp_client_id       = var.mcp_client_id
    })
  )
}

# Private-link redirector for the browser extension
# (docs/1.x/browser-extension-plan.md, Phase 7). Served at
# https://admin.<control_domain>/private-link -- an extensionless key so the
# URL carries no .html, which is why the object is managed here with an
# explicit content type rather than shipped through the react bundle's
# `aws s3 sync` (the CLI would guess binary/octet-stream and browsers would
# download it). The target URL travels in the fragment, which never reaches
# S3 or CloudFront.
resource "aws_s3_object" "private_link" {
  bucket        = var.bucket
  key           = "/private-link"
  content_type  = "text/html"
  cache_control = "no-cache"
  content       = file("${path.module}/templates/private-link.html")
  etag          = md5(file("${path.module}/templates/private-link.html"))
}

# OAuth redirect target for the browser extension's tab-based sign-in
# (Safari has no WebExtensions identity API; docs/browser-extension.md
# section 4). Same extensionless-key-with-explicit-content-type rationale
# as private-link above. The matching redirect URI is registered on the
# extension's Cognito app client in modules/user_pool.
resource "aws_s3_object" "extension_auth" {
  bucket        = var.bucket
  key           = "/extension-auth"
  content_type  = "text/html"
  cache_control = "no-cache"
  content       = file("${path.module}/templates/extension-auth.html")
  etag          = md5(file("${path.module}/templates/extension-auth.html"))
}

# Associated-domain documents for the native clients' Password AutoFill
# (docs/password-autofill.md). Both live under /.well-known on the admin
# origin, which is the host the web app's login is saved against, so a
# password manager that matches the app to this domain offers that login
# (and its one-time code) on the native sign-in form. Each is published
# only when the operator has supplied the platform identity it names;
# an empty document would be worse than none (Apple caches a fetched
# AASA for hours). Both are extensionless keys with an explicit JSON
# content type, like private-link above. Apple fetches the AASA through
# its own CDN, and Android's assetlinks.json must be served without a
# redirect, so both sit on the default (S3) cache behaviour.
resource "aws_s3_object" "apple_app_site_association" {
  count         = var.apple_team_id != "" ? 1 : 0
  bucket        = var.bucket
  key           = "/.well-known/apple-app-site-association"
  content_type  = "application/json"
  cache_control = "no-cache"
  content       = local.apple_app_site_association
  etag          = md5(local.apple_app_site_association)
}

resource "aws_s3_object" "assetlinks" {
  count         = length(var.android_signing_cert_fingerprints) > 0 ? 1 : 0
  bucket        = var.bucket
  key           = "/.well-known/assetlinks.json"
  content_type  = "application/json"
  cache_control = "no-cache"
  content       = local.assetlinks
  etag          = md5(local.assetlinks)
}

locals {
  # Bundle identifiers of the two app targets in apple/project.yml. The
  # watch app and the extensions never show a sign-in form.
  apple_app_site_association = jsonencode({
    webcredentials = {
      apps = [
        "${var.apple_team_id}.com.cabalmail.Cabalmail",
        "${var.apple_team_id}.com.cabalmail.CabalmailMac",
      ]
    }
  })

  # applicationId in android/app/build.gradle.kts. Only get_login_creds:
  # the app registers no https intent filters, so handle_all_urls would
  # claim App Links it cannot open.
  assetlinks = jsonencode([{
    relation = ["delegate_permission/common.get_login_creds"]
    target = {
      namespace                = "android_app"
      package_name             = "com.cabalmail.android"
      sha256_cert_fingerprints = var.android_signing_cert_fingerprints
    }
  }])
}

# Runtime configuration for Node Lambdas
resource "aws_s3_object" "node_config" {
  bucket       = var.bucket
  key          = "/node_config.js"
  content_type = "text/javascript"
  content = templatefile("${path.module}/templates/node_config.js.tftpl", {
    invoke_url     = "https://${aws_api_gateway_rest_api.gateway.id}.execute-api.${var.region}.amazonaws.com/${var.stage_name}",
    domains        = var.domains,
    control_domain = var.control_domain
  })
  etag = md5(templatefile("${path.module}/templates/node_config.js.tftpl", {
    invoke_url     = "https://${aws_api_gateway_rest_api.gateway.id}.execute-api.${var.region}.amazonaws.com/${var.stage_name}",
    domains        = var.domains,
    control_domain = var.control_domain
    })
  )
}

# Bucket for app cache.
#
# Versioning is intentionally off: every object here is a short-lived or
# regenerable derivative (cached .eml bodies and attachment parts,
# outbound attachment staging, queued Sent copies, BIMI renders, archived
# DMARC and CAA report artifacts) and the lifecycle rule below expires all
# of them after two days, so retaining noncurrent versions would add cost
# with nothing to recover. CKV_AWS_21 / AWS-0090 are suppressed for this
# bucket alone - the durable buckets (modules/s3, modules/front_door) do
# version.
resource "aws_s3_bucket" "cache" {
  #checkov:skip=CKV_AWS_21:Transient cache - all objects expire after two days (lifecycle rule below); versioning would only retain regenerable derivatives.
  bucket = "cache.${var.control_domain}"
}

# Expire every object two days after it is written.
#
# Both rules use an empty filter, which applies them to the whole bucket.
# Keys begin with a username ({user}/{folder}/{uid}/...) or a fixed prefix
# (outbound/, sent-pending/, bimi/, dmarc/, caa/), so the whole bucket is
# the only scope that covers all of them. Lifecycle filters only include,
# so a longer-lived prefix would need its own bucket rather than an
# exception here.
#
# The second rule reclaims storage from multipart uploads that never
# completed - Lambda-side uploads (boto3's upload_fileobj) switch to
# multipart above its threshold, and orphaned parts are billed while
# invisible in an object listing. Seven days matches the two access-log
# buckets (modules/s3_access_logs, modules/elb).
resource "aws_s3_bucket_lifecycle_configuration" "expire_attachments" {
  bucket = aws_s3_bucket.cache.bucket
  rule {
    id = "expire_attachments"
    filter {}
    expiration {
      days = 2
    }
    status = "Enabled"
  }
  rule {
    id = "abort_incomplete_uploads"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
    status = "Enabled"
  }
}

# Make the bucvket stay private
resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.cache.bucket

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Server access logs -> shared target bucket (modules/s3_access_logs), the
# CKV_AWS_18 / AWS-0089 audit trail. This is the one content bucket reached
# directly by clients (CORS presigned GET/PUT) and Lambdas, so its access
# records have the most audit value despite the two-day object expiry.
resource "aws_s3_bucket_logging" "cache" {
  bucket        = aws_s3_bucket.cache.bucket
  target_bucket = var.access_logs_bucket
  target_prefix = "cache/"
}

# Allow the admin web client to XHR-fetch cached .eml bodies for the reader's
# View-source modal (GET) and to PUT outbound-attachment bodies directly to
# the staging prefix (issue #377). Apple clients bypass CORS entirely.
resource "aws_s3_bucket_cors_configuration" "cache" {
  bucket = aws_s3_bucket.cache.bucket

  cors_rule {
    allowed_methods = ["GET", "PUT"]
    allowed_origins = ["https://admin.${var.control_domain}"]
    allowed_headers = ["*"]
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}
