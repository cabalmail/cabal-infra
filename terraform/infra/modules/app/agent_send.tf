# Sending for agents (docs/agent-access.md, "Sending").
#
#   mcp Lambda (send_message tool)  ->  agent_send  ->  smtp-out
#
# A function of its own, so the one that parses mail and feeds written by
# strangers holds no means to send: it can only invoke this one, which checks
# the grant's own rules (sender, recipients, daily limit) on every message.
# No API Gateway route and no resource policy: the mcp role's
# lambda:InvokeFunction below is the only grant to call it in this stack.

resource "aws_iam_role" "agent_send" {
  name = "agent_send_role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action    = "sts:AssumeRole"
        Effect    = "Allow"
        Principal = { Service = "lambda.amazonaws.com" }
        Sid       = "agentSendSid"
      }
    ]
  })
}

resource "aws_iam_role_policy" "agent_send" {
  #checkov:skip=CKV_AWS_290:the only unconstrained write actions are the EC2 ENI trio for VPC-attached Lambda networking - Lambda-managed interface ARNs only exist at runtime (mirrors AWSLambdaVPCAccessExecutionRole)
  #checkov:skip=CKV_AWS_355:same statement - ec2:Describe* has no resource-level scoping and the ENI create/delete targets are runtime values
  name = "agent_send_policy"
  role = aws_iam_role.agent_send.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # The submission login, read once at import by helper.py.
        Effect   = "Allow"
        Action   = ["ssm:GetParameter"]
        Resource = "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/cabal/master_password"
      },
      {
        # The grant row with the owner's sending rules, read-only.
        Effect   = "Allow"
        Action   = ["dynamodb:Query"]
        Resource = "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-agent-grants/index/user-index"
      },
      {
        # Whether the owner still has the sending address, and the display
        # name that goes in From.
        Effect = "Allow"
        Action = ["dynamodb:GetItem"]
        Resource = [
          "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-addresses",
          "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-user-preferences",
        ]
      },
      {
        # Which request_ids have been sent, and how many messages today.
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:DeleteItem",
        ]
        Resource = "arn:aws:dynamodb:${var.region}:${data.aws_caller_identity.current.account_id}:table/cabal-rate-limits"
      },
      {
        # The Sent copy, staged for append_sent the way /send stages its own.
        Effect = "Allow"
        Action = ["s3:PutObject"]
        # iam-wildcard-ok: runtime-only S3 object keys under the sent-pending/ prefix
        Resource = "arn:aws:s3:::cache.${var.control_domain}/sent-pending/*"
      },
      {
        Effect = "Allow"
        Action = [
          "sqs:SendMessage",
          "sqs:GetQueueUrl",
        ]
        Resource = aws_sqs_queue.append_sent.arn
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "${aws_cloudwatch_log_group.agent_send.arn}:*"
      },
      {
        # iam-wildcard-ok: EC2 ENI actions for VPC-attached Lambda networking.
        # Lambda-created interface ARNs only exist at runtime and Describe*
        # has no resource-level scoping; mirrors the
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

resource "aws_cloudwatch_log_group" "agent_send" {
  name              = "/cabal/lambda/agent_send"
  retention_in_days = 365
}

data "aws_s3_object" "agent_send_hash" {
  bucket = var.bucket
  key    = "lambda/agent_send.zip.base64sha256"
}

#tfsec:ignore:aws-lambda-enable-tracing
resource "aws_lambda_function" "agent_send" {
  #checkov:skip=CKV_AWS_115: shared-pool concurrency is the point; a per-function reserve would starve the API lambdas
  #checkov:skip=CKV_AWS_116: invoked synchronously by the mcp Lambda, which reports the failure to the caller; there is no async event to dead-letter
  #checkov:skip=CKV_AWS_272: code-signing is not part of this repo's Lambda supply chain (zips are hash-pinned at build; see build-api-one.sh)
  #checkov:skip=CKV_AWS_50: X-Ray tracing is not used anywhere in this stack (see the tfsec ignore above)
  s3_bucket        = var.bucket
  s3_key           = "lambda/agent_send.zip"
  source_code_hash = data.aws_s3_object.agent_send_hash.body
  function_name    = "agent_send"
  role             = aws_iam_role.agent_send.arn
  handler          = "function.handler"
  runtime          = "python3.13"
  architectures    = ["arm64"]
  # Under the mcp Lambda's 27 s wait for it, and well under the 60 s a claim
  # on a request_id lasts (CLAIM_SECONDS in the function).
  timeout     = 25
  memory_size = 256

  # Same VPC posture as /send: submission goes to smtp-out's internal name.
  vpc_config {
    subnet_ids         = var.private_subnet_ids
    security_group_ids = [aws_security_group.lambda.id]
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.agent_send.name
  }

  environment {
    variables = {
      CONTROL_DOMAIN              = var.control_domain
      SMTP_INTERNAL_HOST          = var.smtp_internal_host
      USER_PREFERENCES_TABLE_NAME = "cabal-user-preferences"
    }
  }

  # The role policy as well as the log group: CreateFunction validates that
  # the execution role can manage ENIs (vpc_config) at creation time.
  depends_on = [
    aws_cloudwatch_log_group.agent_send,
    aws_iam_role_policy.agent_send,
  ]

  lifecycle {
    ignore_changes = [s3_key, s3_object_version, source_code_hash]
  }
}

# The only permission to call it. Kept beside the function rather than in the
# mcp role's own policy, so what may send is readable in one file.
resource "aws_iam_role_policy" "mcp_invoke_agent_send" {
  name = "mcp_invoke_agent_send"
  role = aws_iam_role.mcp.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["lambda:InvokeFunction"]
        Resource = aws_lambda_function.agent_send.arn
      }
    ]
  })
}
