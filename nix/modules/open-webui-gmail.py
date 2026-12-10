"""Configure the one approved MCP connector and start the pinned Open WebUI."""

import base64
import hashlib
import json
import os
from pathlib import Path

from cryptography.fernet import Fernet


SCOPE = "https://www.googleapis.com/auth/gmail.readonly"
GMAIL_URL = "https://gmailmcp.googleapis.com/mcp/v1self"
GOOGLE_ISSUER = "https://accounts.google.com"


def gmail_connection(env):
    client_info = {
        "client_id": env.pop("GMAIL_MCP_CLIENT_ID"),
        "client_secret": env.pop("GMAIL_MCP_CLIENT_SECRET"),
        "scope": SCOPE,
        "redirect_uris": [env["WEBUI_URL"] + "/oauth/clients/mcp:gmail/callback"],
        "grant_types": ["authorization_code", "refresh_token"],
        "response_types": ["code"],
        "token_endpoint_auth_method": "client_secret_post",
        "issuer": GOOGLE_ISSUER + "/.well-known/openid-configuration",
        "resource": GMAIL_URL,
        "server_metadata": {
            "issuer": GOOGLE_ISSUER,
            "authorization_endpoint": GOOGLE_ISSUER + "/o/oauth2/v2/auth",
            "token_endpoint": "https://oauth2.googleapis.com/token",
            "response_types_supported": ["code"],
            "code_challenge_methods_supported": ["S256"],
        },
    }
    if not all(client_info[key].strip() for key in ("client_id", "client_secret")):
        raise SystemExit("Gmail OAuth client credentials are empty")

    # Match Open WebUI's OAuth client-info format and key derivation.
    key = env.get("OAUTH_CLIENT_INFO_ENCRYPTION_KEY", env["WEBUI_SECRET_KEY"]).encode()
    if len(key) != 44:
        key = base64.urlsafe_b64encode(hashlib.sha256(key).digest())
    encrypted_client = Fernet(key).encrypt(json.dumps(client_info).encode()).decode()
    return {
        "type": "mcp",
        "url": GMAIL_URL,
        "path": "",
        "auth_type": "oauth_2.1_static",
        "key": None,
        "config": {
            "enable": True,
            "function_name_filter_list": "search_threads,get_thread",
            "access_grants": [{"principal_type": "user", "principal_id": "*", "permission": "read"}],
        },
        "info": {
            "id": "gmail",
            "name": "Gmail",
            "description": "Search and read your Gmail threads",
            "oauth_scope": SCOPE,
            "oauth_resource_parameter": "omit",
            "oauth_client_info": encrypted_client,
        },
    }


def enable_linked_gmail_in_chat(path):
    source = path.read_text(encoding="utf-8")
    anchor = "        tool_ids = metadata.get('tool_ids', None)\n        log.debug('tool_ids=%r', tool_ids)"
    updated = """        tool_ids = metadata.get('tool_ids', None)
        if (
            metadata.get('session_id')
            and metadata.get('params', {}).get('function_calling') != 'legacy'
            and 'server:mcp:gmail' not in (tool_ids or [])
            and await request.app.state.oauth_client_manager.get_oauth_token(user.id, 'mcp:gmail')
        ):
            tool_ids = [*(tool_ids or []), 'server:mcp:gmail']
        log.debug('tool_ids=%r', tool_ids)"""
    if updated in source:
        return
    if source.count(anchor) != 1:
        raise SystemExit("Unsupported Open WebUI tool resolution for Gmail")
    path.write_text(source.replace(anchor, updated), encoding="utf-8")


if __name__ == "__main__":
    env = dict(os.environ)
    env["TOOL_SERVER_CONNECTIONS"] = json.dumps([gmail_connection(env)])
    enable_linked_gmail_in_chat(Path("/app/backend/open_webui/utils/middleware.py"))
    os.execvpe("bash", ["bash", "/app/backend/start.sh"], env)
