-- T3.HTTP.Catalog, t3-elixir 0.6.4. Path parameters are positional in named calls.
-- Each entry is { group, name, method, path, encoding }.
---@class T3Metadata
---@field descriptor T3Procedure
---@field environment_id fun(client:T3HTTP): string?, T3Error?

---@class T3Auth
---@field session T3Procedure
---@field browser_session T3Procedure
---@field token T3Procedure
---@field web_socket_ticket T3Procedure
---@field web_socket_ticket_for fun(client:T3HTTP, use:string, opts?:T3Options): T3Response?, T3Error?
---@field pairing_credential T3Procedure
---@field revoke_pairing_link T3Procedure
---@field revoke_client T3Procedure
---@field revoke_other_clients T3Procedure
---@field approve_connect_device T3Procedure
---@field revoke_connect_device T3Procedure

---@class T3OAuth
---@field protected_resource T3Procedure
---@field mcp_protected_resource T3Procedure
---@field authorization_server T3Procedure
---@field register T3Procedure
---@field authorize T3Procedure
---@field approval T3Procedure
---@field decision T3Procedure
---@field token T3Procedure
---@field revoke T3Procedure

---@class T3Orchestration
---@field shell_snapshot T3Procedure
---@field thread_snapshot fun(client:T3HTTP, threadId:string, opts?:T3Options): T3Response?, T3Error?
---@field thread_transcript fun(client:T3HTTP, threadId:string, opts?:T3Options): T3Response?, T3Error?
---@field thread_bounded_snapshot fun(client:T3HTTP, threadId:string, opts?:T3Options): T3Response?, T3Error?
---@field thread_history_page fun(client:T3HTTP, threadId:string, opts?:T3Options): T3Response?, T3Error?

---@class T3Projects
---@field snapshot T3Procedure
---@field mutate T3Procedure

---@class T3PullRequests
---@field diff T3Procedure

---@class T3Voice
---@field cloud_keys T3Procedure
---@field set_cloud_key fun(client:T3HTTP, provider:string, opts?:T3Options): T3Response?, T3Error?
---@field cloud_models T3Procedure
---@field transcribe_cloud fun(client:T3HTTP, provider:string, opts?:T3Options): T3Response?, T3Error?
---@field status T3Procedure
---@field prepare_model T3Procedure
---@field models T3Procedure
---@field download_model T3Procedure
---@field select_model T3Procedure
---@field cancel_model_download T3Procedure
---@field remove_model T3Procedure
---@field link_models T3Procedure
---@field update_acceleration T3Procedure
---@field update_model_unload_timeout T3Procedure
---@field transcribe T3Procedure
---@field post_process T3Procedure

---@class T3Connect
---@field link_proof T3Procedure
---@field relay_config T3Procedure
---@field link_state T3Procedure
---@field check_reachability T3Procedure
---@field unlink T3Procedure
---@field preferences T3Procedure
---@field live_activity_preference T3Procedure
---@field health T3Procedure
---@field mint_credential T3Procedure

---@class T3PeerLink
---@field client_pairing T3Procedure

---@class T3Webhooks
---@field post fun(client:T3HTTP, hookId:string, token:string, opts?:T3Options): T3Response?, T3Error?
---@field put fun(client:T3HTTP, hookId:string, token:string, opts?:T3Options): T3Response?, T3Error?
---@field patch fun(client:T3HTTP, hookId:string, token:string, opts?:T3Options): T3Response?, T3Error?
---@field get fun(client:T3HTTP, hookId:string, token:string, opts?:T3Options): T3Response?, T3Error?

return {
  { "metadata", "descriptor", "GET", "/.well-known/t3/environment", "none" },

  { "auth", "session", "GET", "/api/auth/session", "none" },
  { "auth", "browser_session", "POST", "/api/auth/browser-session", "json" },
  { "auth", "token", "POST", "/oauth/token", "form" },
  { "auth", "web_socket_ticket", "POST", "/api/auth/websocket-ticket", "none" },
  { "auth", "web_socket_ticket_for", "POST", "/api/auth/websocket-ticket/:use", "none" },
  { "auth", "pairing_credential", "POST", "/api/auth/pairing-token", "json" },
  { "auth", "revoke_pairing_link", "POST", "/api/auth/pairing-links/revoke", "json" },
  { "auth", "revoke_client", "POST", "/api/auth/clients/revoke", "json" },
  { "auth", "revoke_other_clients", "POST", "/api/auth/clients/revoke-others", "none" },
  { "auth", "approve_connect_device", "POST", "/api/auth/connect-devices/approve", "json" },
  { "auth", "revoke_connect_device", "POST", "/api/auth/connect-devices/revoke", "json" },

  { "oauth", "protected_resource", "GET", "/.well-known/oauth-protected-resource", "none" },
  { "oauth", "mcp_protected_resource", "GET", "/.well-known/oauth-protected-resource/mcp", "none" },
  { "oauth", "authorization_server", "GET", "/.well-known/oauth-authorization-server", "none" },
  { "oauth", "register", "POST", "/oauth/mcp/register", "json" },
  { "oauth", "authorize", "GET", "/oauth/mcp/authorize", "none" },
  { "oauth", "approval", "POST", "/oauth/mcp/approval", "json" },
  { "oauth", "decision", "POST", "/oauth/mcp/decision", "json" },
  { "oauth", "token", "POST", "/oauth/mcp/token", "form" },
  { "oauth", "revoke", "POST", "/oauth/mcp/revoke", "json" },

  { "orchestration", "shell_snapshot", "GET", "/api/orchestration/shell", "none" },
  { "orchestration", "thread_snapshot", "GET", "/api/orchestration/threads/:threadId", "none" },
  { "orchestration", "thread_transcript", "GET", "/api/orchestration/threads/:threadId/transcript", "none" },
  { "orchestration", "thread_bounded_snapshot", "GET", "/api/orchestration/threads/:threadId/bounded", "none" },
  { "orchestration", "thread_history_page", "GET", "/api/orchestration/threads/:threadId/history", "none" },

  { "projects", "snapshot", "GET", "/api/projects", "none" },
  { "projects", "mutate", "POST", "/api/projects/mutate", "json" },

  { "pull_requests", "diff", "POST", "/api/pull-requests/diff", "json" },

  { "voice", "cloud_keys", "GET", "/api/voice/cloud/keys", "none" },
  { "voice", "set_cloud_key", "POST", "/api/voice/cloud/:provider/key", "json" },
  { "voice", "cloud_models", "GET", "/api/voice/cloud/openrouter/models", "none" },
  { "voice", "transcribe_cloud", "POST", "/api/voice/cloud/:provider/transcribe", "body" },
  { "voice", "status", "GET", "/api/voice/status", "none" },
  { "voice", "prepare_model", "POST", "/api/voice/models/prepare", "none" },
  { "voice", "models", "GET", "/api/voice/models", "none" },
  { "voice", "download_model", "POST", "/api/voice/models/download", "json" },
  { "voice", "select_model", "POST", "/api/voice/models/select", "json" },
  { "voice", "cancel_model_download", "POST", "/api/voice/models/cancel", "json" },
  { "voice", "remove_model", "POST", "/api/voice/models/remove", "json" },
  { "voice", "link_models", "POST", "/api/voice/models/link", "json" },
  { "voice", "update_acceleration", "POST", "/api/voice/acceleration", "json" },
  { "voice", "update_model_unload_timeout", "POST", "/api/voice/model-unload-timeout", "json" },
  { "voice", "transcribe", "POST", "/api/voice/transcribe", "body" },
  { "voice", "post_process", "POST", "/api/voice/post-process", "json" },

  { "connect", "link_proof", "POST", "/api/connect/link-proof", "json" },
  { "connect", "relay_config", "POST", "/api/connect/relay-config", "json" },
  { "connect", "link_state", "GET", "/api/connect/link-state", "none" },
  { "connect", "check_reachability", "POST", "/api/connect/reachability", "none" },
  { "connect", "unlink", "POST", "/api/connect/unlink", "none" },
  { "connect", "preferences", "POST", "/api/connect/preferences", "json" },
  { "connect", "live_activity_preference", "POST", "/api/connect/live-activity-preference", "json" },
  { "connect", "health", "POST", "/api/t3-connect/health", "json" },
  { "connect", "mint_credential", "POST", "/api/t3-connect/mint-credential", "json" },

  { "peer_link", "client_pairing", "POST", "/api/peer-link/client-pairing", "json" },

  { "webhooks", "post", "POST", "/api/hooks/:hookId/:token", "raw" },
  { "webhooks", "put", "PUT", "/api/hooks/:hookId/:token", "raw" },
  { "webhooks", "patch", "PATCH", "/api/hooks/:hookId/:token", "raw" },
  { "webhooks", "get", "GET", "/api/hooks/:hookId/:token", "raw" },
}
