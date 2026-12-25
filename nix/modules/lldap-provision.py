import argparse
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request


def request(url, path, payload=None, token=None):
    data = None
    headers = {}
    if payload is not None:
        data = json.dumps(payload).encode()
        headers["Content-Type"] = "application/json"
    if token is not None:
        headers["Authorization"] = f"Bearer {token}"

    req = urllib.request.Request(f"{url}{path}", data=data, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=10) as response:
            body = response.read()
    except urllib.error.HTTPError as err:
        body = err.read().decode(errors="replace")
        raise RuntimeError(f"lldap-provision: HTTP {err.code} from {path}: {body}") from err
    return json.loads(body.decode()) if body else {}


def wait_for_lldap(url):
    for attempt in range(30):
        try:
            urllib.request.urlopen(f"{url}/health", timeout=2).close()
            return
        except (urllib.error.URLError, TimeoutError):
            if attempt == 29:
                raise RuntimeError("lldap-provision: LLDAP not ready after 30 s")
            time.sleep(1)


def gql(url, token, query):
    response = request(url, "/api/graphql", {"query": query}, token=token)
    errors = response.get("errors")
    if errors:
        raise RuntimeError(f"lldap-provision: GraphQL error: {errors}")
    return response.get("data", {})


def quote(value):
    return json.dumps(value)


def password_env_name(username):
    return f"LLDAP_PASS_{username.upper().replace('-', '_')}"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", required=True)
    parser.add_argument("--desired", required=True)
    parser.add_argument("--admin-password-file", required=True)
    parser.add_argument("--set-password", required=True)
    args = parser.parse_args()

    with open(args.desired) as desired_file:
        desired = json.load(desired_file)

    wait_for_lldap(args.url)

    with open(args.admin_password_file) as password_file:
        admin_password = password_file.read().rstrip("\n")

    login = request(
        args.url,
        "/auth/simple/login",
        {"username": "admin", "password": admin_password},
    )
    token = login.get("token")
    if not token:
        raise RuntimeError("lldap-provision: auth failed")

    groups = {
        group["displayName"]: group["id"]
        for group in gql(args.url, token, "{ groups { id displayName } }").get("groups", [])
    }

    for group in desired.get("groups", []):
        name = group["name"]
        if name not in groups:
            print(f"lldap-provision: creating group {name}")
            created = gql(
                args.url,
                token,
                f"mutation {{ createGroup(name: {quote(name)}) {{ id displayName }} }}",
            )["createGroup"]
            groups[created["displayName"]] = created["id"]

    existing_users = gql(args.url, token, "{ users { id groups { displayName } } }").get("users", [])
    users = {user["id"] for user in existing_users}
    memberships = {
        user["id"]: {group["displayName"] for group in user.get("groups", [])}
        for user in existing_users
    }

    for user in desired.get("users", []):
        uid = user["username"]
        if uid not in users:
            email = user["email"]
            display_name = user.get("displayName") or uid
            print(f"lldap-provision: creating user {uid}")
            gql(
                args.url,
                token,
                "mutation { "
                "createUser(user: { "
                f"id: {quote(uid)}, "
                f"email: {quote(email)}, "
                f"displayName: {quote(display_name)} "
                "}) { id } "
                "}",
            )
            users.add(uid)

        pass_file = os.environ.get(password_env_name(uid))
        if pass_file and os.path.isfile(pass_file):
            with open(pass_file) as password_file:
                user_password = password_file.read().rstrip("\n")
            print(f"lldap-provision: setting password for {uid}")
            subprocess.run(
                [
                    args.set_password,
                    "--base-url",
                    args.url,
                    "--token",
                    token,
                    "--username",
                    uid,
                    "--password",
                    user_password,
                ],
                check=True,
                stdout=subprocess.DEVNULL,
            )

        for group_name in user.get("groups", []):
            group_id = groups.get(group_name)
            if group_id is None:
                print(f"lldap-provision: unknown group {group_name} for {uid}", file=sys.stderr)
                continue
            if group_name in memberships.get(uid, set()):
                continue
            try:
                gql(
                    args.url,
                    token,
                    "mutation { "
                    f"addUserToGroup(userId: {quote(uid)}, groupId: {group_id}) {{ ok }} "
                    "}",
                )
                memberships.setdefault(uid, set()).add(group_name)
            except Exception as err:
                print(err, file=sys.stderr)

    print("lldap-provision: done")


if __name__ == "__main__":
    main()
