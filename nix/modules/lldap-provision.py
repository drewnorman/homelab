"""Add declared LLDAP users and memberships, or strictly verify without writes."""

import argparse
import http.client
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path


class ProvisionError(Exception):
    """Only sanitized messages belong in the journal."""


def request(url, path, payload, token=None):
    headers = {"Content-Type": "application/json"}
    if token is not None:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(f"{url}{path}", data=json.dumps(payload).encode(), headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=10) as response:
            return json.load(response)
    except urllib.error.HTTPError as err:
        raise ProvisionError(f"HTTP {err.code} from {path}") from None
    except (OSError, ValueError, http.client.HTTPException):
        raise ProvisionError(f"request failed for {path}") from None


def wait_for_lldap(url):
    for attempt in range(30):
        try:
            urllib.request.urlopen(f"{url}/health", timeout=2).close()
            return
        except (urllib.error.URLError, TimeoutError):
            if attempt == 29:
                raise ProvisionError("LLDAP not ready after 30 attempts") from None
            time.sleep(1)


def secret(path):
    if not path:
        raise ProvisionError("missing password file setting")
    try:
        value = Path(path).read_text().rstrip("\n")
    except OSError:
        raise ProvisionError("cannot read configured password file") from None
    if not value:
        raise ProvisionError("empty password file")
    return value


def password_key(uid):
    return f"LLDAP_PASS_{uid.upper().replace('-', '_')}"


def validate(desired):
    groups = {g["name"]: g for g in desired["groups"]}
    if "" in groups or len(groups) != len(desired["groups"]):
        raise ProvisionError("empty or duplicate group name")
    keys = set()
    for user in desired["users"]:
        uid = user["username"]
        key = password_key(uid)
        if not uid or key in keys:
            raise ProvisionError("empty username or colliding password keys")
        keys.add(key)
        if not set(user["groups"]) <= groups.keys():
            raise ProvisionError("undeclared group reference")
    return groups


def directory(gql):
    data = gql("{ groups { id displayName } users { id groups { displayName } } }")
    groups = {group["displayName"]: group["id"] for group in data["groups"]}
    if any(type(group_id) is not int for group_id in groups.values()):
        raise ProvisionError("invalid directory group ID")
    memberships = {
        user["id"]: {group["displayName"] for group in user["groups"]} for user in data["users"]
    }
    if len(groups) != len(data["groups"]) or len(memberships) != len(data["users"]):
        raise ProvisionError("ambiguous directory response")
    return groups, memberships


def discrepancies(users, groups, actual, memberships):
    if any(u["username"] not in memberships for u in users):
        raise ProvisionError("declared account missing from directory")
    for name, group in groups.items():
        expected = {u["username"] for u in users if name in u["groups"]}
        found = {uid for uid, names in memberships.items() if name in names}
        if name not in actual:
            yield name, "group missing"
        elif expected - found:
            yield name, "required membership missing"
        if group["exactMembership"] and found - expected:
            yield name, "unexpected membership"


def set_password(args, token, uid, password):
    # subprocess.run opens a fresh stdin pipe and closes it after this one request.
    payload = json.dumps({
        "base_url": args.url, "username": uid, "token": token, "password": password,
    }).encode("utf-8")
    try:
        result = subprocess.run(
            [args.set_password],
            input=payload,
            env={},
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=60,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        raise ProvisionError("password synchronization failed") from None
    if result.returncode:
        raise ProvisionError("password synchronization failed")


def reconcile(args, gql, token, groups, users, actual, memberships):
    # Read every configured file before making any change, including group creation.
    passwords = {
        u["username"]: secret(os.environ.get(password_key(u["username"])))
        for u in users
        if u["hasPassword"]
    }
    failures = []
    for name in sorted(groups.keys() - actual.keys()):
        try:
            data = gql(f"mutation {{ createGroup(name: {json.dumps(name)}) {{ id displayName }} }}")
            created = data.get("createGroup")
            if (
                not isinstance(created, dict)
                or created.get("displayName") != name
                or type(created.get("id")) is not int
                or created["id"] in actual.values()
            ):
                raise ProvisionError("invalid group creation result")
            actual[name] = created["id"]
        except ProvisionError as err:
            failures.append((name, f"group creation failed ({err})"))

    for user in users:
        uid = user["username"]
        if uid not in memberships:
            data = gql(
                "mutation { createUser(user: { "
                f"id: {json.dumps(uid)}, email: {json.dumps(user['email'])}, "
                f"displayName: {json.dumps(user['displayName'] or uid)} "
                "}) { id } }"
            )
            if data.get("createUser") != {"id": uid}:
                raise ProvisionError("account creation failed")

        if uid in passwords:
            set_password(args, token, uid, passwords[uid])

        for name in dict.fromkeys(user["groups"]):
            if name not in actual or name in memberships.get(uid, set()):
                continue
            try:
                data = gql(
                    "mutation { "
                    f"addUserToGroup(userId: {json.dumps(uid)}, groupId: {actual[name]}) {{ ok }} "
                    "}"
                )
                result = data.get("addUserToGroup")
                if not isinstance(result, dict) or result.get("ok") is not True:
                    raise ProvisionError("mutation not acknowledged")
            except ProvisionError as err:
                failures.append((name, f"membership update failed ({err})"))
    return failures


def run(args):
    desired = json.loads(Path(args.desired).read_text())
    groups = validate(desired)
    users = desired["users"]
    wait_for_lldap(args.url)
    login = request(
        args.url,
        "/auth/simple/login",
        {"username": "admin", "password": secret(args.admin_password_file)},
    )
    token = login.get("token")
    if not token:
        raise ProvisionError("authentication failed")

    def gql(query):
        response = request(args.url, "/api/graphql", {"query": query}, token=token)
        if response.get("errors") or not isinstance(response.get("data"), dict):
            raise ProvisionError("GraphQL request failed")
        return response["data"]

    actual, memberships = directory(gql)
    failures = []
    if args.apply:
        failures = reconcile(args, gql, token, groups, users, actual, memberships)
        actual, memberships = directory(gql)

    failures.extend(discrepancies(users, groups, actual, memberships))
    for name, issue in failures:
        print(f"lldap-provision: {name}: {issue}", file=sys.stderr)
    if failures:
        if args.verify or any(groups[name]["requiredForStartup"] for name, _ in failures):
            raise ProvisionError("membership verification failed")
        print(
            "lldap-provision: WARNING: noncritical group errors, verify before rollout",
            file=sys.stderr,
        )
    else:
        print("lldap-provision: directory memberships verified")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", required=True)
    parser.add_argument("--desired", required=True)
    parser.add_argument("--admin-password-file", required=True)
    parser.add_argument("--set-password", required=True)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--apply", action="store_true")
    mode.add_argument("--verify", action="store_true")
    try:
        run(parser.parse_args())
    except ProvisionError as err:
        sys.exit(f"lldap-provision: {err}")
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        sys.exit("lldap-provision: invalid configuration, directory response or local I/O failure")


if __name__ == "__main__":
    main()
