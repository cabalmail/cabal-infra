locals {
  supported_lambdas = {
    list_folders = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = true
      cache_ttl = 60
    },
    folder_status = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = true
      cache_ttl = 15
    },
    list_messages = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = true
      cache_ttl = 15
    },
    search_envelopes = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list_envelopes = {
      runtime = "python3.13"

      method = "GET"
      memory = 128
      cache  = true
      # Personalised response: not cached at the gateway, so a revoked token
      # cannot read another caller's cached private data within the TTL window.
      cache_ttl = 0
    },
    fetch_message = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 1024
      cache     = true
      cache_ttl = 0 # personalised: not gateway-cached (see list_envelopes)
    },
    fetch_bimi = {
      runtime = "python3.13"

      method = "GET"
      memory = 1024
      cache  = true
      # Non-personalised: keyed by sender domain, identical for every caller,
      # so a shared gateway cache is safe and worthwhile.
      cache_ttl = 3600
    },
    list_attachments = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 1024
      cache     = true
      cache_ttl = 0 # personalised: not gateway-cached (see list_envelopes)
    },
    fetch_attachment = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 1024
      cache     = true
      cache_ttl = 0 # personalised: not gateway-cached (see list_envelopes)
    },
    fetch_inline_image = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 1024
      cache     = true
      cache_ttl = 0 # personalised: not gateway-cached (see list_envelopes)
    },
    set_flag = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = true
      cache_ttl = 0
    },
    new_folder = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = true
      cache_ttl = 0
    },
    delete_folder = {
      runtime = "python3.13"

      method    = "DELETE"
      memory    = 128
      cache     = true
      cache_ttl = 0
    },
    subscribe_folder = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = true
      cache_ttl = 0
    },
    unsubscribe_folder = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = true
      cache_ttl = 0
    },
    move_messages = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = true
      cache_ttl = 0
    },
    purge_messages = {
      runtime = "python3.13"

      method    = "DELETE"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    empty_trash = {
      runtime = "python3.13"

      method    = "DELETE"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    mark_folder_read = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    send = {
      runtime = "python3.13"

      method = "PUT"
      # Bumped from 128 MB so the function can stage and MIME-encode
      # attachments fetched from S3 (the /upload_url path) without
      # tripping out-of-memory at the server-side cap of 25 MB.
      memory    = 512
      cache     = true
      cache_ttl = 0
    },
    save_draft = {
      runtime = "python3.13"

      method = "PUT"
      # Same compose pipeline as /send (attachments staged from S3 and
      # MIME-encoded in memory), so it needs the same headroom.
      memory    = 512
      cache     = false
      cache_ttl = 0
    },
    upload_url = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    new = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    revoke = {
      runtime = "python3.13"

      method    = "DELETE"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    confirm_address = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    suspend_address = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    reinstate_address = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    set_favorite = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list_users = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    confirm_user = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    disable_user = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    enable_user = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    delete_user = {
      runtime = "python3.13"

      method    = "DELETE"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list_dmarc_reports = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list_caa_reports = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    check_dns_record = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    repair_dns_record = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list_addresses_admin = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    assign_address = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    unassign_address = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    new_address_admin = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    get_preferences = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    set_preferences = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    # RSS reader API (docs/1.x/rss-implementation-plan.md, phase 3). Flat
    # endpoints like the rest of the gateway; reads are GET with query
    # strings, writes carry a JSON body. rss_subscribe probes the feed
    # document (network + feedparser) and rss_list_items merges pages across
    # feeds, so both get more memory than the DynamoDB-only endpoints.
    rss_subscribe = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 256
      cache     = false
      cache_ttl = 0
    },
    rss_unsubscribe = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_update_subscription = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_list_subscriptions = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_new_folder = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_update_folder = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_delete_folder = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_list_items = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 256
      cache     = false
      cache_ttl = 0
    },
    rss_get_item = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_set_item_state = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_mark_all_read = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    rss_opml_import = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 256
      cache     = false
      cache_ttl = 0
    },
    rss_opml_export = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    get_rules = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    set_rules = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    get_nav_state = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    set_nav_state = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list_user_domain_access = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    set_user_domain_access = {
      runtime = "python3.13"

      method    = "PUT"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list_my_domains = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    push_register = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    push_deregister = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    # Agent access grants (docs/1.x/agent-mail-access-plan.md, Phase A):
    # the signed-in owner mints, lists and revokes the bearer tokens an MCP
    # client presents at /mcp. DynamoDB only.
    new_agent_grant = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    list_agent_grants = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    revoke_agent_grant = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    # Agent access settings (docs/1.x/agent-access-settings-plan.md): the
    # owner's on/off switch for /mcp and the list of agents (minted tokens
    # and OAuth sign-ins) with rename and remove. DynamoDB only.
    get_agent_access = {
      runtime = "python3.13"

      method    = "GET"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    set_agent_access = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    update_agent = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    revoke_agent = {
      runtime = "python3.13"

      method    = "POST"
      memory    = 128
      cache     = false
      cache_ttl = 0
    },
    push_envelope = {
      runtime = "python3.13"

      method = "POST"
      # Fetches and MIME-parses the full message on a cache miss (same code
      # path as fetch_message) to extract the sender/subject/snippet, so it
      # needs more than the 128 MB floor.
      memory    = 512
      cache     = false
      cache_ttl = 0
    }
  }
}

data "aws_s3_objects" "check" {
  for_each = local.supported_lambdas
  bucket   = var.bucket
  prefix   = "lambda/${each.key}.zip.base64sha256"
}

locals {
  lambdas = {
    for l in keys(local.supported_lambdas) :
    l => local.supported_lambdas[l]
    if length(data.aws_s3_objects.check[l].keys) > 0
  }
}

locals {
  # API Gateway resolves method settings by longest match, not by merge: a
  # per-method entry REPLACES the `*/*` defaults for that method rather than
  # inheriting the fields it leaves out (#1223). Anything that writes a
  # per-method override therefore has to restate the whole observability
  # policy, so it lives here once and both `aws_api_gateway_method_settings`
  # resources read it. test_api_gateway_method_overrides.py fails if one of
  # them stops.
  method_observability = {
    metrics_enabled = true
    # data_trace logs full request/response bodies to CloudWatch. For a mail
    # API that means addresses, message content, and tokens - keep it off.
    data_trace_enabled = false
    # ERROR, not INFO: at INFO every call writes a multi-KB execution-log line
    # for a mail API. The access-log stream (set on the stage) already captures
    # caller, method, path, status, and latency - the useful per-request signal.
    logging_level = "ERROR"
  }
}
