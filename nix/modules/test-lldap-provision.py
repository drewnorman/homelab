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


def group(name, required=True, exact=False):
    return {"name": name, "requiredForStartup": required, "exactMembership": exact}


class ProvisionTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.desired = {
            "groups": [group("media")],
            "users": [
                {
                    "username": name,
                    "email": f"{name}@example.org",
                    "displayName": "",
                    "groups": ["media"],
                    "hasPassword": True,
                }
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
        self.password.return_value.returncode = 0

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
        return {
            "data": {
                "groups": [{"displayName": g, "id": i} for g, i in self.groups.items()],
                "users": [
                    {"id": u, "groups": [{"displayName": g} for g in groups]}
                    for u, groups in self.memberships.items()
                ],
            }
        }

    def mutate(self, query):
        self.assertIn('addUserToGroup(userId: "second", groupId: 1)', query)
        self.memberships["second"].add("media")
        return {"data": {"addUserToGroup": {"ok": True}}}

    def invoke(self, *flags):
        config = self.root / "desired.json"
        config.write_text(json.dumps(self.desired))
        argv = [
            "lldap-provision",
            "--url",
            "http://localhost",
            "--desired",
            str(config),
            "--admin-password-file",
            str(self.root / "admin"),
            "--set-password",
            "setter",
            *(flags or ["--apply"]),
        ]
        with (
            patch.object(sys, "argv", argv),
            patch.dict(os.environ, self.env, clear=True),
            redirect_stdout(self.output),
            redirect_stderr(self.output),
        ):
            provision.main()

    def test_existing_memberships_and_password_slots(self):
        self.invoke()
        self.assertEqual(self.mutations, [])
        self.assertEqual(self.memberships["first-user"], {"media", "extra"})
        self.assertEqual(self.password.call_count, 2)
        for call, (user, password) in zip(
            self.password.call_args_list,
            [("first-user", "primary-fixture"), ("second", "secondary-fixture")],
            strict=True,
        ):
            self.assertEqual(call.args, (["setter"],))
            self.assertEqual(call.kwargs["env"], {})
            self.assertEqual(call.kwargs["stdout"], provision.subprocess.DEVNULL)
            self.assertEqual(call.kwargs["stderr"], provision.subprocess.DEVNULL)
            self.assertEqual(json.loads(call.kwargs["input"]), {
                "base_url": "http://localhost", "username": user,
                "token": "token-fixture", "password": password,
            })

    def test_special_characters_survive_the_pipe_and_environment_is_not_inherited(self):
        value = '  quote " and \\ and snowman ☃\nsecond line  '
        (self.root / "primary").write_text(value + "\n")
        self.env["LLDAP_USER_PASSWORD"] = "stale-fixture"
        self.env["HTTPS_PROXY"] = "http://proxy.example.org"
        self.invoke()
        call = self.password.call_args_list[0]
        self.assertEqual(json.loads(call.kwargs["input"])["password"], value)
        self.assertEqual(call.kwargs["env"], {})
        self.assertNotIn(value, self.output.getvalue())

    def test_adds_missing_membership_only_once(self):
        self.memberships["second"].clear()
        self.invoke()
        self.invoke()
        self.assertEqual(len(self.mutations), 1)
        self.assertEqual(self.password.call_count, 4)

    def add_ai(self):
        self.desired["groups"].extend(
            [
                group("ai_users", required=False),
                group("ai_admins", required=False, exact=True),
            ]
        )
        self.desired["users"][0]["groups"].extend(["ai_users", "ai_admins"])
        self.groups.update(ai_users=2, ai_admins=3)
        self.memberships["first-user"].update(["ai_users", "ai_admins"])

    def test_verify_never_writes_or_needs_household_secrets(self):
        self.add_ai()
        self.env.clear()
        self.invoke("--verify")
        del self.groups["ai_admins"]
        self.memberships["first-user"].remove("ai_admins")
        with self.assertRaisesRegex(SystemExit, "verification failed"):
            self.invoke("--verify")
        self.assertEqual(self.mutations, [])
        self.password.assert_not_called()

    def test_creates_missing_group_and_checks_membership(self):
        self.groups.clear()
        self.memberships["first-user"].clear()
        self.memberships["second"].clear()

        def create(query):
            if "createGroup" in query:
                self.groups["media"] = 5
                return {"data": {"createGroup": {"displayName": "media", "id": 5}}}
            self.assertIn("groupId: 5", query)
            uid = "second" if '"second"' in query else "first-user"
            self.memberships[uid].add("media")
            return {"data": {"addUserToGroup": {"ok": True}}}

        with patch.object(self, "mutate", side_effect=create):
            self.invoke()
            self.invoke("--verify")
        self.assertEqual(len(self.mutations), 3)

    def test_invalid_group_creation_is_fatal_for_required_group(self):
        self.groups.clear()
        with (
            patch.object(self, "mutate", return_value={"data": {"createGroup": None}}),
            self.assertRaisesRegex(SystemExit, "verification failed"),
        ):
            self.invoke()
        self.assertIn("group creation failed", self.output.getvalue())

    def test_missing_account_is_created_then_verified(self):
        del self.memberships["second"]
        with self.assertRaisesRegex(SystemExit, "account missing"):
            self.invoke("--verify")

        def create(query):
            if "createUser" in query:
                self.memberships["second"] = set()
                return {"data": {"createUser": {"id": "second"}}}
            self.memberships["second"].add("media")
            return {"data": {"addUserToGroup": {"ok": True}}}

        with patch.object(self, "mutate", side_effect=create):
            self.invoke()
        self.assertEqual(len(self.mutations), 2)

    def test_unacknowledged_media_mutation_fails_even_if_readback_matches(self):
        self.memberships["second"].clear()

        def reject(query):
            self.memberships["second"].add("media")
            return {"data": {"addUserToGroup": {"ok": False}}}

        with (
            patch.object(self, "mutate", side_effect=reject),
            self.assertRaisesRegex(SystemExit, "verification failed"),
        ):
            self.invoke()
        self.assertIn("not acknowledged", self.output.getvalue())

    def test_acknowledgement_cannot_replace_readback(self):
        self.memberships["second"].clear()
        response = {"data": {"addUserToGroup": {"ok": True}}}
        with (
            patch.object(self, "mutate", return_value=response),
            self.assertRaisesRegex(SystemExit, "verification failed"),
        ):
            self.invoke()
        self.assertIn("required membership missing", self.output.getvalue())

    def test_ai_errors_warn_on_startup_and_block_strict_verification(self):
        self.add_ai()
        self.memberships["first-user"].difference_update(["ai_users", "ai_admins"])
        del self.groups["ai_admins"]
        with patch.object(self, "mutate", return_value={"errors": [{"message": "private-detail"}]}):
            self.invoke()
            with self.assertRaisesRegex(SystemExit, "verification failed"):
                self.invoke("--verify")
        self.assertEqual(len(self.mutations), 2)
        output = self.output.getvalue()
        self.assertIn("ai_admins: group creation failed", output)
        self.assertIn("ai_users: membership update failed", output)
        self.assertIn("WARNING", output)
        self.assertNotIn("private-detail", output)
        self.assertNotIn("first-user", output)

    def test_unexpected_admin_outside_declared_accounts_is_preserved_and_reported(self):
        self.add_ai()
        self.memberships["another"] = {"ai_admins"}
        self.invoke()
        with self.assertRaisesRegex(SystemExit, "verification failed"):
            self.invoke("--verify")
        self.assertIn("unexpected membership", self.output.getvalue())
        self.assertEqual(self.mutations, [])

    def test_invalid_references_and_key_collisions_precede_mutations(self):
        second = self.desired["users"][1]
        second["groups"].append("unknown")
        with self.assertRaisesRegex(SystemExit, "undeclared group"):
            self.invoke()
        second["groups"].pop()
        second["username"] = "FIRST_USER"
        with self.assertRaisesRegex(SystemExit, "colliding"):
            self.invoke()
        provision.request.assert_not_called()
        self.password.assert_not_called()

    def test_missing_and_empty_password_prevent_all_writes(self):
        self.groups.clear()
        path = self.root / "secondary"
        path.write_text("\n")
        with self.assertRaisesRegex(SystemExit, "empty password"):
            self.invoke()
        path.unlink()
        with self.assertRaisesRegex(SystemExit, "cannot read"):
            self.invoke()
        self.env.clear()
        with self.assertRaisesRegex(SystemExit, "missing password"):
            self.invoke()
        self.assertEqual(self.mutations, [])
        self.password.assert_not_called()

    def test_password_failure_does_not_log_command_or_secrets(self):
        self.password.return_value.returncode = 1
        with self.assertRaisesRegex(SystemExit, "synchronization failed") as error:
            self.invoke()
        self.assertNotIn("fixture", str(error.exception) + self.output.getvalue())
        self.assertEqual(self.password.call_args.args[0], ["setter"])
        self.password.assert_called_once()

    def test_helper_timeout_or_launch_error_is_sanitized_without_retry(self):
        for error in (provision.subprocess.TimeoutExpired("token-fixture", 1),
                      OSError("primary-fixture")):
            with self.subTest(error=type(error).__name__):
                self.password.reset_mock()
                self.password.side_effect = error
                with self.assertRaisesRegex(SystemExit, "synchronization failed") as failure:
                    self.invoke()
                self.password.assert_called_once()
                self.assertNotIn("fixture", str(failure.exception) + self.output.getvalue())

    def test_authentication_or_directory_failure_stops_before_writes(self):
        for response in ({}, {"token": "token-fixture", "errors": [{"message": "private"}]}):
            provision.request.side_effect = None
            provision.request.return_value = response
            with self.assertRaises(SystemExit) as error:
                self.invoke()
            self.assertNotIn("private", str(error.exception))
        self.password.assert_not_called()


if __name__ == "__main__":
    unittest.main()
