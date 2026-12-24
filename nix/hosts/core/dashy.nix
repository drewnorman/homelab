{
  config,
  pkgs,
  coreSettings,
  ...
}:

let
  inherit (coreSettings) grafanaHealthUrl;

  dashyConfig = import ./dashy-config.nix { inherit pkgs coreSettings; };
in
{
  virtualisation.oci-containers.containers.dashy = {
    image = "docker.io/lissy93/dashy:4.0.0";
    cmd = [
      "sh"
      "-lc"
      ''
        node <<'JS' || exit 1
        const fs = require("fs");
        const path = "/app/services/status-check.js";
        let content = fs.readFileSync(path, "utf8");
        function patch(before, after) {
          if (content.includes(after)) return;
          if (!content.includes(before)) throw new Error("Unsupported Dashy status-check.js");
          content = content.replace(before, after);
        }
        patch(
          "module.exports = (paramStr, render) => {\n",
          'module.exports = (paramStr, render) => {\n  paramStr = paramStr && paramStr.replace(/^\\/\\?/, "?");\n',
        );
        // Dashy also accepts 2xx and some 3xx responses when acceptCodes is set.
        patch(
          "  const startTime = new Date();",
          '  const isGrafanaHealth = url === "${grafanaHealthUrl}";\n  const startTime = new Date();',
        );
        patch(
          "    maxRedirects,\n",
          "    maxRedirects: isGrafanaHealth ? 0 : maxRedirects,\n",
        );
        patch(
          "      const successStatus = getResponseType(statusCode, validCodes);",
          "      const successStatus = isGrafanaHealth ? statusCode === 200 : getResponseType(statusCode, validCodes);",
        );
        fs.writeFileSync(path, content);
        JS
        exec node server.js
      ''
    ];
    extraOptions = [ "--network=host" ];
    volumes = [
      "${dashyConfig}:/app/user-data/conf.yml:ro"
      "/etc/localtime:/etc/localtime:ro"
    ];
    environment = {
      NODE_ENV = "production";
      PORT = "8082";
      TZ = config.time.timeZone;
    };
  };
}
