{
  config,
  lib,
  pkgs,
  coreSettings,
  ...
}:

let
  inherit (coreSettings) domain local;

  openWebuiVersion = "0.14.3";
  openWebuiImage = "ghcr.io/open-webui/open-webui:v${openWebuiVersion}@sha256:49abb55aed2a250949a39c37078a997b8ab3df6a4dee1affc3e52f706349d076";
  gmailSecrets = ../../secrets/open-webui-gmail.yaml;
  gmailEnabled = builtins.pathExists gmailSecrets;
  openaiPolicyGateway =
    pkgs.writers.writePython3Bin "openai-policy-gateway"
      {
        flakeIgnore = [ "E501" ];
      }
      (
        lib.removePrefix "#!/usr/bin/env python3\n" (
          builtins.readFile ../../modules/openai-policy-gateway.py
        )
      );
in
{
  users.groups.openai-gateway = { };
  users.users.openai-gateway = {
    isSystemUser = true;
    group = "openai-gateway";
  };

  sops.secrets.openai-api-key = {
    sopsFile = ../../secrets/open-webui.yaml;
    owner = "openai-gateway";
    group = "openai-gateway";
    mode = "0400";
    restartUnits = [
      "openai-policy-gateway.service"
      "podman-open-webui.service"
    ];
  };
  sops.secrets.open-webui-secret-key = {
    sopsFile = ../../secrets/open-webui.yaml;
    owner = "root";
    mode = "0400";
    restartUnits = [ "podman-open-webui.service" ];
  };
  sops.secrets.gmail-mcp-client-id = lib.mkIf gmailEnabled {
    sopsFile = gmailSecrets;
    restartUnits = [ "podman-open-webui.service" ];
  };
  sops.secrets.gmail-mcp-client-secret = lib.mkIf gmailEnabled {
    sopsFile = gmailSecrets;
    restartUnits = [ "podman-open-webui.service" ];
  };
  sops.templates."open-webui.env" = {
    owner = "root";
    mode = "0400";
    content = ''
      WEBUI_SECRET_KEY=${config.sops.placeholder.open-webui-secret-key}
    ''
    + lib.optionalString gmailEnabled ''
      GMAIL_MCP_CLIENT_ID=${config.sops.placeholder.gmail-mcp-client-id}
      GMAIL_MCP_CLIENT_SECRET=${config.sops.placeholder.gmail-mcp-client-secret}
    '';
  };

  systemd.services.openai-policy-gateway = {
    description = "Fail-closed OpenAI Responses policy gateway";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment = {
      LISTEN_HOST = "127.0.0.1";
      LISTEN_PORT = "8084";
      OPENAI_API_KEY_FILE = config.sops.secrets.openai-api-key.path;
      ENABLE_GMAIL = lib.boolToString gmailEnabled;
    };
    serviceConfig = {
      Type = "simple";
      ExecStart = "${openaiPolicyGateway}/bin/openai-policy-gateway";
      Restart = "on-failure";
      RestartSec = "5s";
      User = "openai-gateway";
      Group = "openai-gateway";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
    };
  };

  virtualisation.oci-containers.containers.open-webui = {
    image = openWebuiImage;
    cmd = lib.optionals gmailEnabled [
      "python3"
      "/open-webui-gmail.py"
    ];
    dependsOn = [ ];
    environmentFiles = [ config.sops.templates."open-webui.env".path ];
    environment = {
      HOST = "127.0.0.1";
      PORT = "8083";
      WEBUI_URL = "https://ai.${domain}";
      WEBUI_NAME = "Homelab AI";
      WEBUI_BANNERS = builtins.toJSON [
        {
          id = "ai-cost-notice";
          type = "info";
          title = "Usage and privacy";
          content =
            "Prompts, conversation context, attachments, search queries, and retrieved public content may be sent to OpenAI. Reasoning tokens and retrieved web content are billed. OpenAI's project dashboard is the authoritative dollar total."
            + lib.optionalString gmailEnabled " When you connect Gmail, Homelab AI can search and read your mail in chat. Relevant excerpts may be sent to OpenAI and saved in chat history.";
          dismissible = true;
          timestamp = 0;
        }
      ];
      WEBUI_AUTH = "true";
      WEBUI_AUTH_TRUSTED_EMAIL_HEADER = "Remote-Email";
      WEBUI_AUTH_TRUSTED_NAME_HEADER = "Remote-Name";
      WEBUI_AUTH_TRUSTED_ROLE_HEADER = "X-OpenWebUI-Role";
      ENABLE_SIGNUP = "false";
      ENABLE_LOGIN_FORM = "false";
      DEFAULT_USER_ROLE = "user";
      ENABLE_PERSISTENT_CONFIG = "false";
      ENABLE_OLLAMA_API = "false";
      ENABLE_OPENAI_API = "true";
      OPENAI_API_BASE_URL = "http://${local.aiGateway}/v1";
      OPENAI_API_KEY = "policy-gateway";
      OPENAI_API_CONFIGS = builtins.toJSON {
        "0" = {
          enable = true;
          api_type = "responses";
          connection_type = "external";
          model_ids = [ ];
        };
      };
      DEFAULT_MODELS = "economy";
      ENABLE_WEB_SEARCH = "false";
      ENABLE_IMAGE_GENERATION = "false";
      ENABLE_CODE_EXECUTION = "false";
      ENABLE_CODE_INTERPRETER = "false";
      ENABLE_API_KEYS = "false";
      ENABLE_TOOLS = "false";
      ENABLE_FUNCTIONS = "false";
      ENABLE_TOOL_SERVERS = lib.boolToString gmailEnabled;
      ENABLE_AUTOMATIONS = "false";
      CHAT_RESPONSE_MAX_TOOL_CALL_ITERATIONS = "8";
      ENABLE_OPENAI_API_PASSTHROUGH = "false";
      BYPASS_MODEL_ACCESS_CONTROL = "true";
      ENABLE_EVALUATION_ARENA_MODELS = "false";
      ENABLE_COMMUNITY_SHARING = "false";
      ENABLE_ADMIN_CHAT_ACCESS = "false";
      ENABLE_ADMIN_EXPORT = "false";
      ENABLE_ADMIN_ANALYTICS = "true";
      USER_PERMISSIONS_WORKSPACE_MODELS_ACCESS = "false";
      USER_PERMISSIONS_WORKSPACE_KNOWLEDGE_ACCESS = "false";
      USER_PERMISSIONS_WORKSPACE_TOOLS_ACCESS = "false";
      USER_PERMISSIONS_WORKSPACE_PROMPTS_ACCESS = "false";
      USER_PERMISSIONS_FEATURES_API_KEYS = "false";
      USER_PERMISSIONS_FEATURES_WEB_SEARCH = "false";
      USER_PERMISSIONS_FEATURES_IMAGE_GENERATION = "false";
      USER_PERMISSIONS_FEATURES_CODE_INTERPRETER = "false";
      ENABLE_RESPONSES_API_STATEFUL = "false";
      RAG_EMBEDDING_ENGINE = "openai";
      BYPASS_EMBEDDING_AND_RETRIEVAL = "true";
      AUDIO_STT_ENGINE = "";
      AUDIO_TTS_ENGINE = "";
    };
    extraOptions = [
      "--network=host"
      "--cpus=1"
      "--memory=1g"
      "--memory-swap=1g"
      "--pids-limit=512"
      "--cap-drop=all"
      "--security-opt=no-new-privileges"
    ];
    volumes = [
      "/var/lib/open-webui:/app/backend/data"
      "/etc/localtime:/etc/localtime:ro"
    ]
    ++ lib.optionals gmailEnabled [
      "${../../modules/open-webui-gmail.py}:/open-webui-gmail.py:ro"
    ];
  };
  systemd.services.podman-open-webui = {
    after = [ "openai-policy-gateway.service" ];
    requires = [ "openai-policy-gateway.service" ];
  };
}
