"""Regression tests for the Gmail and public search boundary."""

import os
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch


MODULE = Path(__file__).with_name("openai-policy-gateway.py")
GMAIL_SEARCH = {
    "type": "function",
    "name": "gmail_search_threads",
    "description": "Find threads",
    "parameters": {"type": "object", "properties": {}},
}


def build_request(gmail_enabled, payload):
    with patch.dict(os.environ, {"OPENAI_API_KEY_FILE": "/unused", "ENABLE_GMAIL": gmail_enabled}):
        gateway = runpy.run_path(os.getenv("OPENAI_POLICY_GATEWAY_MODULE", str(MODULE)))
    return gateway["responses_request"](payload, gateway["MODELS"]["economy"])


class GatewayTest(unittest.TestCase):
    def test_disabled_gmail_keeps_normal_web_search(self):
        request = build_request("false", {"tools": [GMAIL_SEARCH]})
        self.assertEqual(request["tools"], [{"type": "web_search", "search_context_size": "medium"}])
        self.assertEqual(request["max_tool_calls"], 3)

    def test_only_approved_gmail_functions_are_forwarded(self):
        payload = {
            "tools": [
                {**GMAIL_SEARCH, "key": "private-key"},
                {**GMAIL_SEARCH, "name": "gmail_get_thread"},
                {**GMAIL_SEARCH, "name": "gmail_send_message"},
                {"type": "mcp", "authorization": "private-token"},
                {"type": "web_search_preview"},
            ],
            "store": True,
            "previous_response_id": "other-chat",
            "instructions": "Client instructions",
        }
        request = build_request("true", payload)
        self.assertEqual(request["tools"][0], {**GMAIL_SEARCH, "strict": False})
        self.assertEqual(request["tools"][1]["name"], "gmail_get_thread")
        self.assertEqual([tool["type"] for tool in request["tools"]], ["function", "function", "web_search"])
        self.assertFalse(request["store"])
        self.assertNotIn("previous_response_id", request)
        self.assertEqual(request["include"], ["reasoning.encrypted_content"])
        self.assertIn("Client instructions", request["instructions"])

    def test_replayed_email_is_excluded_from_hosted_search(self):
        payload = {
            "input": [{"type": "function_call_output", "call_id": "mail-call", "output": "Private email"}],
            "tools": [GMAIL_SEARCH],
        }
        request = build_request("true", payload)
        self.assertEqual(request["input"], payload["input"])
        self.assertEqual([tool["type"] for tool in request["tools"]], ["function"])
        self.assertNotIn("max_tool_calls", request)
        self.assertNotIn("Use hosted web search", request["instructions"])
        self.assertNotIn("tools", build_request("false", payload))


if __name__ == "__main__":
    unittest.main()
