# Homelab AI

Sign in at `https://ai.lab.example.org` through Authelia. The `ai_users`
group grants access and `ai_admins` selects the administrator role.
[Open WebUI](../nix/hosts/core/ai.nix) sends requests through a local
[policy gateway](../nix/modules/openai-policy-gateway.py), which reads
the workload API key from SOPS.

## OpenAI project

The [OpenAI root](../terraform/openai/) manages the project, service
account, permissions, model access, rate limits and spend alerts. Follow
the [state precautions](deployment.md#opentofu-state) and private billing
and rollout notes. Preserve the existing project and notification email.
The provider reads `OPENAI_ADMIN_KEY` from the operator's environment.
Keep it out of OpenTofu variables, plans, CI and the VM.

Set the Admin key in the operator shell and plan from the repository root.

```sh
cp -n terraform/openai/terraform.tfvars.example terraform/openai/terraform.tfvars
"$EDITOR" terraform/openai/terraform.tfvars
tofu -chdir=terraform/openai init -backend-config=../../.secrets/gcs.tfbackend
tofu -chdir=terraform/openai plan -out=tfplan-openai
```

Review the plan before running `tofu -chdir=terraform/openai apply tfplan-openai`.
Keep the project and service account destruction guards. Follow the
[example settings](../terraform/openai/terraform.tfvars.example) for rate
limit discovery and the organization policies required before enabling
hosted tool permissions.

Run [`scripts/bootstrap-openai-key.sh`](../scripts/bootstrap-openai-key.sh)
to replace the initial placeholder in `nix/secrets/open-webui.yaml`.
The script can also read the operator-only encrypted Admin key. For an
intentional rotation, use `--rotate`, [deploy](deployment.md#deploy-lab-core)
and verify the new workload key before revoking the previous one.

## Gmail

The Gmail connector uses Google's Gmail MCP server to search and read threads
with each user's own Google authorization. Connect once in **+ → Tools → Gmail**,
then ask about your email in any chat. **Disconnect OAuth** in the same menu
stops future Gmail access. Excerpts used to answer a question go to OpenAI and
can remain in saved chats after disconnecting.

To enable the connector, set up a Google Cloud project with the Gmail API and
Gmail MCP API. Create a multi-user OAuth web client, select **Use this client
for an AI-powered agent**, and request only `gmail.readonly`. Register
`https://ai.lab.example.org/oauth/clients/mcp:gmail/callback` as the authorized
redirect URI. For a pilot with personal Gmail accounts, add those accounts as
External test users. Google expires External Testing refresh tokens after seven
days. See [Google's Gmail MCP setup](https://developers.google.com/workspace/gmail/api/guides/configure-mcp-server)
and [Google's refresh token limits](https://developers.google.com/identity/protocols/oauth2/#expiration).

From `nix/`, use `sops secrets/open-webui-gmail.yaml` to set both keys.
Include only the encrypted file in the deployment checkout.
The connector is disabled when the file is absent.

```yaml
gmail-mcp-client-id: "Google OAuth web client ID"
gmail-mcp-client-secret: "Google OAuth web client secret"
```

## Upgrades and verification

Back up `/var/lib/open-webui` with the service stopped before upgrading Open
WebUI, and retain the existing `open-webui-secret-key`. The upgrade can migrate
the database. If it needs to be rolled back, stop the service and restore the
pre-upgrade backup before starting the previous image. After deployment, connect
two Homelab AI users to separate mailboxes and verify that each can find only
their own test messages. Check ordinary web research and disconnect one user
to confirm the other user's Gmail access still works.
