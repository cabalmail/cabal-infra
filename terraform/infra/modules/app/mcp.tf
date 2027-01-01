# MCP endpoint for agents (docs/1.x/agent-mail-access-plan.md, Phase A and
# the add-flag step of Phase B; operator guide in docs/agent-access.md).
#
#   POST /mcp  ->  authorize_agent (REQUEST authorizer, bearer token)
#              ->  mcp (stateless streamable-HTTP JSON-RPC; EXAMINE for reads,
#                       a read-write SELECT only for add_flag)
#
# The route sits on the same REST API and stage as the Cognito endpoints but
# authenticates differently: an MCP client cannot run the Cognito SRP + TOTP
# dance, so it presents one of two bearer tokens. Either a long-lived
# `cbl_agt_...` token minted by the owner through new_agent_grant, which the
# authorizer looks up by hash in cabal-agent-grants; or a Cognito access token
# from the OAuth sign-in claude.ai's custom connectors run (the cabal_mcp_client
# app client in modules/user_pool), which the authorizer verifies against the
# pool's signing keys. Either way it hands the grant (user, id, access,
# folders) to the mcp Lambda in requestContext.authorizer. Neither function is
# built by the call module, because that module hard-wires COGNITO_USER_POOLS
# and a policy sized for the full mail surface; these two get roles scoped to
# what they do.

# -- Authorizer --------------------------------------------------

resource "aws_iam_role" "authorize_agent" {
  name = "authorize_agent_role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action    = "sts:AssumeRole"
        Effect    = "Allow"
        Principal = { Service = "lambda.amazonaws.com" }
        Sid       = "authorizeAgentSid"
      }
    ]
  })
}

resource "aws_iam_role_policy" "authorize_agent" {
  name = "authorize_agent_policy"
  role = aws_iam_role.authorize_agent.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # GetItem to resolve a token hash to its grant; UpdateItem only for
        # the throttled last_used_at stamp. No Query: the authorizer never
        # enumerates a user's grants.
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem",
          "dynamodb:UpdateItem",
        ]
        Resource = "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-agent-grants"
      },
      {
        # The owner's agent access switch and OAuth agent rows
        # (docs/1.x/agent-access-settings-plan.md): one Query of the user's
        # partition per request; PutItem to record an OAuth agent the first
        # time it is admitted, UpdateItem for its throttled last-use and
        # sign-in stamps. No DeleteItem.
        Effect = "Allow"
        Action = [
          "dynamodb:Query",
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
        ]
        Resource = "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-agent-access"
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "${aws_cloudwatch_log_group.authorize_agent.arn}:*"
      }
    ]
  })
}

resource "aws_cloudwatch_log_group" "authorize_agent" {
  name              = "/cabal/lambda/authorize_agent"
  retention_in_days = 365
}

data "aws_s3_object" "authorize_agent_hash" {
  bucket = var.bucket
  key    = "lambda/authorize_agent.zip.base64sha256"
}

#tfsec:ignore:aws-lambda-enable-tracing
resource "aws_lambda_function" "authorize_agent" {
  #checkov:skip=CKV_AWS_115: shared-pool concurrency is the point; a per-function reserve would starve the API lambdas
  #checkov:skip=CKV_AWS_116: invoked synchronously by API Gateway, which returns the failure to the caller; there is no async event to dead-letter
  #checkov:skip=CKV_AWS_117: touches only DynamoDB; a VPC placement would add a NAT dependency and cold-start latency to every /mcp request for zero data-plane gain
  #checkov:skip=CKV_AWS_272: code-signing is not part of this repo's Lambda supply chain (zips are hash-pinned at build; see build-api-one.sh)
  #checkov:skip=CKV_AWS_50: X-Ray tracing is not used anywhere in this stack (see the tfsec ignore above)
  s3_bucket        = var.bucket
  s3_key           = "lambda/authorize_agent.zip"
  source_code_hash = data.aws_s3_object.authorize_agent_hash.body
  function_name    = "authorize_agent"
  role             = aws_iam_role.authorize_agent.arn
  handler          = "function.handler"
  runtime          = "python3.13"
  architectures    = ["arm64"]
  # One GetItem and at most one conditional UpdateItem, or for an OAuth
  # token at most one fetch of the pool's signing keys (cached per container),
  # then one Query of cabal-agent-access and at most one write to it.
  timeout     = 10
  memory_size = 128

  # What an OAuth access token must match (see local.mcp_oauth below). A
  # minted cbl_agt_ token ignores all four.
  environment {
    variables = {
      MCP_OAUTH_ISSUER    = local.mcp_oauth.cognito_issuer
      MCP_OAUTH_CLIENT_ID = var.mcp_client_id
      MCP_OAUTH_SCOPE     = var.mcp_scopes.read
      MCP_RESOURCE_URL    = local.mcp_oauth.resource_url
      # Optional, unlike the four above: a token that also carries the flag
      # scope may reach the read_flag access level (adding custom flags), and
      # one that carries both flag and write may reach read_write (also
      # marking read or unread and moving). The agent's own row caps either.
      MCP_OAUTH_FLAG_SCOPE  = var.mcp_scopes.flag
      MCP_OAUTH_WRITE_SCOPE = var.mcp_scopes.write
      # Audit mode unless "true": a user whose agent access switch is off
      # (or has never been set) is logged as would_block and still admitted.
      # Turn on per environment once its users have switched access on.
      ENFORCE_AGENT_ACCESS_TOGGLE = var.enforce_agent_access_toggle ? "true" : "false"
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.authorize_agent.name
  }

  depends_on = [
    aws_cloudwatch_log_group.authorize_agent,
    aws_iam_role_policy.authorize_agent,
  ]

  # Out-of-band Lambda deploys mutate code via aws lambda update-function-code;
  # ignore these so a topology-only Terraform apply does not roll the update
  # back (matches the call module).
  lifecycle {
    ignore_changes = [s3_key, s3_object_version, source_code_hash]
  }
}

resource "aws_api_gateway_authorizer" "agent" {
  name           = "cabal_agent"
  rest_api_id    = aws_api_gateway_rest_api.gateway.id
  type           = "REQUEST"
  authorizer_uri = aws_lambda_function.authorize_agent.invoke_arn
  # A request without an Authorization header is refused by API Gateway
  # before the authorizer runs.
  identity_source = "method.request.header.Authorization"
  # No caching: a revoked grant stops working on the very next request, and
  # the cached policy would otherwise be keyed on the raw token.
  authorizer_result_ttl_in_seconds = 0
}

resource "aws_lambda_permission" "authorize_agent" {
  statement_id  = "AllowExecutionFromAPIGatewayAuthorizer"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.authorize_agent.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "arn:aws:execute-api:${var.region}:${data.aws_caller_identity.current.account_id}:${aws_api_gateway_rest_api.gateway.id}/authorizers/${aws_api_gateway_authorizer.agent.id}"
}

# -- MCP server --------------------------------------------------

resource "aws_iam_role" "mcp" {
  name = "mcp_role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action    = "sts:AssumeRole"
        Effect    = "Allow"
        Principal = { Service = "lambda.amazonaws.com" }
        Sid       = "mcpSid"
      }
    ]
  })
}

# Deliberately narrower than the call module's policy: no S3 message cache,
# no Route 53, SNS, SQS or Cognito, and nothing that writes to DynamoDB or S3.
# It reads the preferences table, for the user's flag palette (the labels of
# their custom flags, and the slots add_flag may set); the RSS tables and
# spilled item bodies, for the feed tools; and the SSM parameters helper.py
# reads at import and per call. Sending is another function's job: a second
# policy, in agent_send.tf, lets this role invoke it.
resource "aws_iam_role_policy" "mcp" {
  #checkov:skip=CKV_AWS_290:the only unconstrained write actions are the EC2 ENI trio for VPC-attached Lambda networking - Lambda-managed interface ARNs only exist at runtime (mirrors AWSLambdaVPCAccessExecutionRole)
  #checkov:skip=CKV_AWS_355:same statement - ec2:Describe* has no resource-level scoping and the ENI create/delete targets are runtime values
  name = "mcp_policy"
  role = aws_iam_role.mcp.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["ssm:GetParameter"]
        Resource = [
          "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/cabal/master_password",
          "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/cabal/maintenance/imap",
        ]
      },
      {
        # Read-only: the palette is the user's to edit, never the agent's.
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem"]
        Resource = "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-user-preferences"
      },
      {
        # Who sent a message (_shared/sent_record.py), read-only, and only
        # those rows: the table also holds rate limits and send claims.
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem"]
        Resource = "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-rate-limits"
        Condition = {
          "ForAllValues:StringLike" = { "dynamodb:LeadingKeys" = ["sentby#*"] }
          Null                      = { "dynamodb:LeadingKeys" = "false" }
        }
      },
      {
        # The feed tools (mcp/feed_tools.py), read-only: which feeds the user
        # follows, and the folders they are filed in. The per-item read state
        # (cabal-rss-user-item-state) is left out because no tool reads it.
        Effect = "Allow"
        Action = ["dynamodb:Query"]
        Resource = [
          "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-rss-subscription",
          "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-rss-folder",
          "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-rss-item/index/by_fetched",
        ]
      },
      {
        # GetItem for one item, BatchGetItem for a page of items and for the
        # feeds' titles and fetch health.
        Effect = "Allow"
        Action = ["dynamodb:GetItem", "dynamodb:BatchGetItem"]
        Resource = [
          "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-rss-item",
          "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-rss-feed",
        ]
      },
      {
        # Item bodies too large for a table row, keyed items/<feed>/<item>.
        Effect = "Allow"
        Action = ["s3:GetObject"]
        # iam-wildcard-ok: runtime-only S3 object keys under the items/ prefix
        Resource = "${aws_s3_bucket.rss_cache.arn}/items/*"
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "${aws_cloudwatch_log_group.mcp.arn}:*"
      },
      {
        # iam-wildcard-ok: EC2 ENI actions for VPC-attached Lambda networking
        # (private-IMAP replumb). Lambda-created interface ARNs only exist at
        # runtime and Describe* has no resource-level scoping; mirrors the
        # AWSLambdaVPCAccessExecutionRole managed policy.
        Effect = "Allow"
        Action = [
          "ec2:CreateNetworkInterface",
          "ec2:DescribeNetworkInterfaces",
          "ec2:DeleteNetworkInterface",
          "ec2:AssignPrivateIpAddresses",
          "ec2:UnassignPrivateIpAddresses",
        ]
        # iam-wildcard-ok: Lambda-managed ENI ARNs only exist at runtime; Describe* has no resource-level scoping
        Resource = "*"
      }
    ]
  })
}

resource "aws_cloudwatch_log_group" "mcp" {
  name              = "/cabal/lambda/mcp"
  retention_in_days = 365
}

data "aws_s3_object" "mcp_hash" {
  bucket = var.bucket
  key    = "lambda/mcp.zip.base64sha256"
}

#tfsec:ignore:aws-lambda-enable-tracing
resource "aws_lambda_function" "mcp" {
  #checkov:skip=CKV_AWS_115: shared-pool concurrency is the point; a per-function reserve would starve the API lambdas
  #checkov:skip=CKV_AWS_116: invoked synchronously by API Gateway, which returns the failure to the caller; there is no async event to dead-letter
  #checkov:skip=CKV_AWS_272: code-signing is not part of this repo's Lambda supply chain (zips are hash-pinned at build; see build-api-one.sh)
  #checkov:skip=CKV_AWS_50: X-Ray tracing is not used anywhere in this stack (see the tfsec ignore above)
  s3_bucket        = var.bucket
  s3_key           = "lambda/mcp.zip"
  source_code_hash = data.aws_s3_object.mcp_hash.body
  function_name    = "mcp"
  role             = aws_iam_role.mcp.arn
  handler          = "function.handler"
  runtime          = "python3.13"
  architectures    = ["arm64"]
  # Matches API Gateway's 29s integration timeout, like the call module.
  timeout = 29
  # get_message MIME-parses a whole message (same as fetch_message).
  memory_size = 512

  # Private-IMAP replumb: same VPC posture as the call-module endpoints.
  vpc_config {
    subnet_ids         = var.private_subnet_ids
    security_group_ids = [aws_security_group.lambda.id]
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.mcp.name
  }

  # helper.py derives the IMAP host from these; this function is defined
  # outside the call module, so it carries its own copy (as append_sent does).
  environment {
    variables = {
      CONTROL_DOMAIN              = var.control_domain
      IMAP_INTERNAL_HOST          = var.imap_internal_host
      IMAP_POOL_ENABLED           = var.imap_pool_enabled ? "true" : "false"
      USER_PREFERENCES_TABLE_NAME = "cabal-user-preferences"
      RSS_CACHE_BUCKET            = aws_s3_bucket.rss_cache.bucket
      AGENT_SEND_FUNCTION         = aws_lambda_function.agent_send.function_name
    }
  }

  # The role policy as well as the log group: CreateFunction validates that
  # the execution role can manage ENIs (vpc_config) at creation time (see the
  # call module's note on the 1.13.0 race).
  depends_on = [
    aws_cloudwatch_log_group.mcp,
    aws_iam_role_policy.mcp,
  ]

  lifecycle {
    ignore_changes = [s3_key, s3_object_version, source_code_hash]
  }
}

resource "aws_lambda_permission" "mcp" {
  statement_id  = "AllowExecutionFromAPIGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.mcp.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "arn:aws:execute-api:${var.region}:${data.aws_caller_identity.current.account_id}:${aws_api_gateway_rest_api.gateway.id}/*/*${aws_api_gateway_resource.mcp.path}"
}

# -- Route -------------------------------------------------------

resource "aws_api_gateway_resource" "mcp" {
  rest_api_id = aws_api_gateway_rest_api.gateway.id
  parent_id   = aws_api_gateway_rest_api.gateway.root_resource_id
  path_part   = "mcp"
}

# POST carries every JSON-RPC message. GET is routed too, only so the server
# can answer it 405 as the streamable-HTTP transport asks of a server that
# offers no server-initiated stream; without it API Gateway would answer a
# client's GET with its own 403. Both sit behind the agent authorizer.
resource "aws_api_gateway_method" "mcp" {
  #checkov:skip=CKV2_AWS_53:the body is JSON-RPC that the mcp Lambda parses and validates per method (bad JSON is answered -32700, bad params -32602); an API Gateway model could only restate the envelope and would turn those protocol errors into opaque 400s
  for_each      = toset(["POST", "GET"])
  rest_api_id   = aws_api_gateway_rest_api.gateway.id
  resource_id   = aws_api_gateway_resource.mcp.id
  http_method   = each.key
  authorization = "CUSTOM"
  authorizer_id = aws_api_gateway_authorizer.agent.id
}

resource "aws_api_gateway_integration" "mcp" {
  for_each                = aws_api_gateway_method.mcp
  rest_api_id             = aws_api_gateway_rest_api.gateway.id
  resource_id             = aws_api_gateway_resource.mcp.id
  http_method             = each.value.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.mcp.invoke_arn
}

locals {
  # Folded into aws_api_gateway_deployment's redeployment trigger in main.tf,
  # the same way the call module's hash_key output is.
  mcp_route_hash_key = jsonencode([
    aws_api_gateway_authorizer.agent,
    aws_api_gateway_resource.mcp,
    aws_api_gateway_method.mcp,
    aws_api_gateway_integration.mcp,
    aws_api_gateway_gateway_response.unauthorized,
  ])
}

# -- OAuth sign-in (claude.ai custom connectors) -----------------
#
# claude.ai's custom connectors authenticate with OAuth, not with a static
# Authorization header, so the server has to tell the client where to sign in.
# The MCP authorization spec does that in three hops:
#
#   1. An unauthenticated request gets a 401 whose WWW-Authenticate header
#      points at the protected resource metadata (RFC 9728).
#   2. That document names /mcp's exact URL and the authorization server.
#   3. The authorization server's metadata (RFC 8414) gives the authorize and
#      token endpoints and says S256 PKCE is supported.
#
# Cognito is the authorization server, but its own discovery document omits
# code_challenge_methods_supported, which MCP clients check before they start,
# so Cabalmail publishes the RFC 8414 document itself: its endpoints are
# Cognito's Hosted UI and token endpoint, and its issuer is the admin origin
# it is served from (an RFC 8414 issuer must match the URL its metadata is
# fetched from). Both documents are static, so they are S3 objects on the
# admin origin, beside the other /.well-known documents in s3.tf.
locals {
  mcp_oauth = {
    # What the user pastes into claude.ai. RFC 9728 requires the metadata's
    # `resource` to match it exactly, path included.
    resource_url = "https://${aws_api_gateway_rest_api.gateway.id}.execute-api.${var.region}.amazonaws.com/${var.stage_name}/mcp"
    admin_origin = "https://admin.${var.control_domain}"
    hosted_ui    = "https://${var.user_pool_domain}.auth.${var.region}.amazoncognito.com"
    # The `iss` claim on every token the pool signs.
    cognito_issuer = "https://cognito-idp.${var.region}.amazonaws.com/${var.user_pool_id}"
  }

  mcp_protected_resource_metadata = jsonencode({
    resource                 = local.mcp_oauth.resource_url
    authorization_servers    = [local.mcp_oauth.admin_origin]
    scopes_supported         = [var.mcp_scopes.read, var.mcp_scopes.flag, var.mcp_scopes.write]
    bearer_methods_supported = ["header"]
    resource_name            = "Cabalmail"
  })

  # No registration_endpoint: Cognito has no dynamic client registration, so
  # the user enters cabal_mcp_client's id in the connector's settings. No
  # offline_access in scopes_supported either: Cognito issues a refresh token
  # on every code grant and would refuse the scope as unknown.
  mcp_authorization_server_metadata = jsonencode({
    issuer                                     = local.mcp_oauth.admin_origin
    authorization_endpoint                     = "${local.mcp_oauth.hosted_ui}/oauth2/authorize"
    token_endpoint                             = "${local.mcp_oauth.hosted_ui}/oauth2/token"
    revocation_endpoint                        = "${local.mcp_oauth.hosted_ui}/oauth2/revoke"
    jwks_uri                                   = "${local.mcp_oauth.cognito_issuer}/.well-known/jwks.json"
    response_types_supported                   = ["code"]
    grant_types_supported                      = ["authorization_code", "refresh_token"]
    code_challenge_methods_supported           = ["S256"]
    token_endpoint_auth_methods_supported      = ["none"]
    revocation_endpoint_auth_methods_supported = ["none"]
    scopes_supported                           = [var.mcp_scopes.read, var.mcp_scopes.flag, var.mcp_scopes.write]
  })
}

resource "aws_s3_object" "mcp_protected_resource_metadata" {
  bucket        = var.bucket
  key           = "/.well-known/oauth-protected-resource"
  content_type  = "application/json"
  cache_control = "no-cache"
  content       = local.mcp_protected_resource_metadata
  etag          = md5(local.mcp_protected_resource_metadata)
}

resource "aws_s3_object" "mcp_authorization_server_metadata" {
  bucket        = var.bucket
  key           = "/.well-known/oauth-authorization-server"
  content_type  = "application/json"
  cache_control = "no-cache"
  content       = local.mcp_authorization_server_metadata
  etag          = md5(local.mcp_authorization_server_metadata)
}

# Hop 1. A REQUEST authorizer cannot set response headers, so the 401 is
# shaped here, as a gateway response. Gateway responses belong to the whole
# REST API, not one route, so every 401 the API returns carries this header,
# including the Cognito authorizer's on the other routes. That should be
# harmless: the header only names a discovery document, no client in this repo
# reads WWW-Authenticate or handles an authentication challenge, a Bearer
# challenge prompts no browser dialog, and the body keeps API Gateway's
# default shape. A missing
# Authorization header is refused by API Gateway before authorize_agent runs,
# and lands here too, which is exactly the probe claude.ai starts with.
resource "aws_api_gateway_gateway_response" "unauthorized" {
  rest_api_id   = aws_api_gateway_rest_api.gateway.id
  response_type = "UNAUTHORIZED"
  status_code   = "401"

  response_templates = {
    "application/json" = "{\"message\":$context.error.messageString}"
  }

  response_parameters = {
    "gatewayresponse.header.WWW-Authenticate" = "'Bearer resource_metadata=\"${local.mcp_oauth.admin_origin}/.well-known/oauth-protected-resource\"'"
  }
}
