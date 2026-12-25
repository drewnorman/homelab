import importlib.util
import io
import json
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch


MODULE_PATH = Path(
    os.environ.get("LLDAP_PROVISION_MODULE", Path(__file__).with_name("lldap-provision.py"))
)
SPEC = importlib.util.spec_from_file_location("lldap_provision", MODULE_PATH)
provision = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(provision)


class ProvisionTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.desired = {
            "groups": [{"name": "media"}],
            "users": [
                {"username": name, "email": f"{name}@example.org", "groups": ["media"]}
                for name in ("first-user", "second")
            ],
        }
        self.env = {}
        for slot, name in (("primary", "FIRST_USER"), ("secondary", "SECOND")):
            path = self.root / slot
            path.write_text(f"{slot}-fixture\n")
            self.env[f"LLDAP_PASS_{name}"] = str(path)
        (self.root / "admin").write_text("admin-fixture\n")
        self.groups = {"media": 1}
        self.memberships = {"first-user": {"media", "extra"}, "second": {"media"}}
        self.mutations = []
        self.output = io.StringIO()
        self.enterContext(patch.object(provision, "wait_for_lldap"))
        self.enterContext(patch.object(provision, "request", side_effect=self.respond))
        self.password = self.enterContext(patch.object(provision.subprocess, "run"))

    def respond(self, url, path, payload, token=None):
        if path == "/auth/simple/login":
            self.assertEqual(payload["password"], "admin-fixture")
            return {"token": "token-fixture"}
        self.assertEqual(path, "/api/graphql")
        self.assertEqual(token, "token-fixture")
        query = payload["query"]
        if query.startswith("mutation"):
            self.mutations.append(query)
            return self.mutate(query)
        return {"data": {
            "groups": [{"displayName": g, "id": i} for g, i in self.groups.items()],
            "users": [
                {"id": u, "groups": [{"displayName": g} for g in groups]}
                for u, groups in self.memberships.items()
            ],
        }}

    def mutate(self, query):
        self.assertIn('addUserToGroup(userId: "second", groupId: 1)', query)
        self.memberships["second"].add("media")
        return {"data": {"addUserToGroup": {"ok": True}}}

    def invoke(self, *flags):
        config = self.root / "desired.json"
        config.write_text(json.dumps(self.desired))
        argv = [
            "lldap-provision", "--url", "http://localhost", "--desired", str(config),
            "--admin-password-file", str(self.root / "admin"), "--set-password", "setter",
            *flags,
        ]
        with patch.object(sys, "argv", argv), patch.dict(os.environ, self.env, clear=True):
            with redirect_stdout(self.output), redirect_stderr(self.output):
                provision.main()

    def test_existing_memberships_and_password_slots(self):
        self.invoke()
        self.assertEqual(self.mutations, [])
        self.assertEqual(self.memberships["first-user"], {"media", "extra"})
        self.assertEqual(
            [call.args[0][-3:] for call in self.password.call_args_list],
            [["first-user", "--password", "primary-fixture"],
             ["second", "--password", "secondary-fixture"]],
        )

    def test_adds_missing_membership_only_once(self):
        self.memberships["second"].clear()
        self.invoke()
        self.invoke()
        self.assertEqual(len(self.mutations), 1)
        self.assertEqual(self.password.call_count, 4)


if __name__ == "__main__":
    unittest.main()
