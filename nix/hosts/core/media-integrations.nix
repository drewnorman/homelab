{ pkgs, coreSettings, ... }:

let
  inherit (coreSettings) domain;
in
{
  systemd.services.media-stack-config = {
    description = "Configure media automation service integrations";
    after = [
      "seerr.service"
      "radarr.service"
      "sonarr.service"
      "qbittorrent.service"
      "prowlarr.service"
      "podman-flaresolverr.service"
    ];
    wants = [
      "seerr.service"
      "radarr.service"
      "sonarr.service"
      "qbittorrent.service"
      "prowlarr.service"
      "podman-flaresolverr.service"
    ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -euo pipefail

      ${pkgs.python3}/bin/python3 <<'PY'
      import json
      import time
      import urllib.error
      import urllib.request
      import xml.etree.ElementTree as ET
      from pathlib import Path

      radarr_config = Path("/var/lib/radarr/.config/Radarr/config.xml")
      sonarr_config = Path("/var/lib/sonarr/.config/NzbDrone/config.xml")
      prowlarr_config = Path("/var/lib/prowlarr/config.xml")
      jellyseerr_settings = Path("/var/lib/private/jellyseerr/config/settings.json")
      radarr_base_url = "http://127.0.0.1:7878/api/v3"
      sonarr_base_url = "http://127.0.0.1:8989/api/v3"
      prowlarr_base_url = "http://127.0.0.1:9696/api/v1"
      seerr_base_url = "http://127.0.0.1:5055/api/v1"

      interactive_search = {
          "enableRss": False,
          "enableAutomaticSearch": False,
          "enableInteractiveSearch": True,
      }

      def read_api_key(path):
          if not path.exists():
              return ""
          return ET.parse(path).getroot().findtext("ApiKey", default="")

      def api(base_url, method, path, api_key, payload=None):
          data = None
          headers = {"X-Api-Key": api_key}
          if payload is not None:
              data = json.dumps(payload).encode("utf-8")
              headers["Content-Type"] = "application/json"
          req = urllib.request.Request(
              f"{base_url}/{path}",
              data=data,
              headers=headers,
              method=method,
          )
          with urllib.request.urlopen(req, timeout=10) as response:
              body = response.read()
          return json.loads(body.decode("utf-8")) if body else None

      def wait_for_radarr(api_key):
          for _ in range(60):
              try:
                  api("http://127.0.0.1:7878/api/v3", "GET", "system/status", api_key)
                  return
              except (OSError, urllib.error.URLError):
                  time.sleep(1)
          raise RuntimeError("Timed out waiting for Radarr API")

      def wait_for_sonarr(api_key):
          for _ in range(60):
              try:
                  api("http://127.0.0.1:8989/api/v3", "GET", "system/status", api_key)
                  return
              except (OSError, urllib.error.URLError):
                  time.sleep(1)
          raise RuntimeError("Timed out waiting for Sonarr API")

      def wait_for_prowlarr(api_key):
          for _ in range(60):
              try:
                  api("http://127.0.0.1:9696/api/v1", "GET", "system/status", api_key)
                  return
              except (OSError, urllib.error.URLError):
                  time.sleep(1)
          raise RuntimeError("Timed out waiting for Prowlarr API")

      def wait_for_flaresolverr():
          payload = {
              "cmd": "sessions.list",
          }
          for _ in range(60):
              try:
                  req = urllib.request.Request(
                      "http://127.0.0.1:8191/v1",
                      data=json.dumps(payload).encode("utf-8"),
                      headers={"Content-Type": "application/json"},
                      method="POST",
                  )
                  with urllib.request.urlopen(req, timeout=70) as response:
                      if response.status == 200:
                          return
              except (OSError, urllib.error.URLError):
                  time.sleep(1)
          raise RuntimeError("Timed out waiting for FlareSolverr API")

      def ensure_tag(base_url, api_key, label):
          tags = api(base_url, "GET", "tag", api_key)
          for tag in tags:
              if tag.get("label") == label:
                  return tag["id"]
          tag = api(base_url, "POST", "tag", api_key, {"label": label})
          return tag["id"]

      def set_field(fields, name, value):
          for field in fields:
              if field.get("name") == name:
                  field["value"] = value
                  return
          fields.append({"name": name, "value": value})

      def save_named(base_url, api_key, endpoint, resources, desired):
          current = next((item for item in resources if item["name"] == desired["name"]), None)
          if current is None:
              return api(base_url, "POST", endpoint, api_key, desired)
          if any(current.get(key) != value for key, value in desired.items()):
              return api(base_url, "PUT", f"{endpoint}/{current['id']}", api_key,
                         {**current, **desired})
          return current

      def ensure_quality_profile(base_url, api_key, name, qualities, format_scores=None):
          format_scores = format_scores or {}
          schema = api(base_url, "GET", "qualityprofile/schema", api_key)
          # Flatten the default Web groups so each source can be ordered explicitly.
          items = [item for entry in schema["items"] for item in (entry["items"] or [entry])]
          by_quality = {item["quality"]["name"]: item["quality"] for item in items}
          selected = set(qualities)
          ordered = [quality for quality in by_quality if quality not in selected] + qualities
          minimum_score = sum(format_scores.values())
          profile = {
              "name": name,
              "upgradeAllowed": False,
              "cutoff": by_quality[qualities[-1]]["id"],
              "items": [
                  {"quality": by_quality[quality], "items": [], "allowed": quality in selected}
                  for quality in ordered
              ],
              "minFormatScore": minimum_score,
              "cutoffFormatScore": minimum_score,
              "minUpgradeFormatScore": 1,
              "formatItems": [
                  {**item, "score": format_scores.get(item["format"], 0)}
                  for item in schema["formatItems"]
              ],
          }
          if "language" in schema:
              profile["language"] = {"id": -1, "name": "Any"}
          profiles = api(base_url, "GET", "qualityprofile", api_key)
          return save_named(base_url, api_key, "qualityprofile", profiles, profile)

      def ensure_season_pack_format(api_key):
          name = "Household Season Pack"
          formats = api(sonarr_base_url, "GET", "customformat", api_key)
          spec = {
              "name": "Season Pack",
              "implementation": "ReleaseTypeSpecification",
              "negate": False,
              "required": True,
              # Value 3 is Sonarr's Season Pack release type.
              "fields": [{"name": "value", "value": 3}],
          }
          desired = {"name": name, "includeCustomFormatWhenRenaming": False, "specifications": [spec]}
          current = next((item for item in formats if item["name"] == name), None)
          if current is None:
              result = api(sonarr_base_url, "POST", "customformat", api_key, desired)
              return result["id"]
          endpoint = f"customformat/{current['id']}"
          result = api(sonarr_base_url, "GET", endpoint, api_key)
          saved_specs = [
              {
                  **{key: saved[key] for key in spec if key != "fields"},
                  "fields": [{"name": field["name"], "value": field["value"]} for field in saved["fields"]],
              }
              for saved in result["specifications"]
          ]
          if result["includeCustomFormatWhenRenaming"] or saved_specs != [spec]:
              api(sonarr_base_url, "PUT", endpoint, api_key, {**desired, "id": current["id"]})
          return result["id"]

      def ensure_root_folder(base_url, api_key, path):
          folders = api(base_url, "GET", "rootfolder", api_key)
          if not any(folder["path"].rstrip("/") == path for folder in folders):
              api(base_url, "POST", "rootfolder", api_key, {"path": path})

      def disable_indexer_automation(base_url, api_key):
          for indexer in api(base_url, "GET", "indexer", api_key):
              if indexer["enableRss"] or indexer["enableAutomaticSearch"]:
                  api(base_url, "PUT", f"indexer/{indexer['id']}?forceSave=true", api_key,
                      {**indexer, **interactive_search})

      def ensure_seerr_server(api_key, service, port, root, profile, external_url, options):
          endpoint = f"settings/{service}"
          servers = api(seerr_base_url, "GET", endpoint, api_key)
          standard_servers = [server for server in servers if not server.get("is4k")]
          current = next((server for server in standard_servers if server["port"] == port), None)
          if current is None:
              current = next((server for server in standard_servers if server.get("isDefault")), None)
          desired = {
              "name": service.capitalize(),
              **(current or {}),
              **options,
              "hostname": "127.0.0.1",
              "port": port,
              "useSsl": False,
              "baseUrl": "",
              "activeProfileId": profile["id"],
              "activeProfileName": profile["name"],
              "activeDirectory": root,
              "isDefault": True,
              "is4k": False,
              "externalUrl": external_url,
              "syncEnabled": True,
              "preventSearch": True,
          }
          if current is None:
              api(seerr_base_url, "POST", endpoint, api_key, desired)
          elif desired != current:
              desired.pop("id")
              api(seerr_base_url, "PUT", f"{endpoint}/{current['id']}", api_key, desired)

      radarr_api_key = read_api_key(radarr_config)
      sonarr_api_key = read_api_key(sonarr_config)
      prowlarr_api_key = read_api_key(prowlarr_config)
      if not radarr_api_key:
          raise RuntimeError("Radarr API key is empty")
      if not sonarr_api_key:
          raise RuntimeError("Sonarr API key is empty")
      wait_for_radarr(radarr_api_key)
      wait_for_sonarr(sonarr_api_key)

      if not prowlarr_api_key:
          raise RuntimeError("Prowlarr API key is empty")
      wait_for_prowlarr(prowlarr_api_key)
      # This Prowlarr instance serves the household media apps. Keep existing
      # profile assignments and seed thresholds, including the default profile.
      sync_profiles_changed = False
      for profile in api(prowlarr_base_url, "GET", "appProfile", prowlarr_api_key):
          if any(profile.get(key) != value for key, value in interactive_search.items()):
              api(prowlarr_base_url, "PUT", f"appProfile/{profile['id']}", prowlarr_api_key,
                  {**profile, **interactive_search})
              sync_profiles_changed = True
      disable_indexer_automation(radarr_base_url, radarr_api_key)
      disable_indexer_automation(sonarr_base_url, sonarr_api_key)

      radarr_download_clients = api("http://127.0.0.1:7878/api/v3", "GET", "downloadclient", radarr_api_key)
      if not any(client.get("implementation") == "QBittorrent" for client in radarr_download_clients):
          api("http://127.0.0.1:7878/api/v3", "POST", "downloadclient", radarr_api_key, {
              "enable": True,
              "protocol": "torrent",
              "priority": 1,
              "removeCompletedDownloads": True,
              "removeFailedDownloads": True,
              "name": "qBittorrent",
              "fields": [
                  {"name": "host", "value": "127.0.0.1"},
                  {"name": "port", "value": 8080},
                  {"name": "useSsl", "value": False},
                  {"name": "urlBase", "value": ""},
                  {"name": "username", "value": ""},
                  {"name": "password", "value": ""},
                  {"name": "movieCategory", "value": "radarr"},
                  {"name": "movieImportedCategory", "value": ""},
                  {"name": "recentMoviePriority", "value": 0},
                  {"name": "olderMoviePriority", "value": 0},
                  {"name": "initialState", "value": 0},
                  {"name": "sequentialOrder", "value": False},
                  {"name": "firstAndLast", "value": False},
                  {"name": "contentLayout", "value": 0},
              ],
              "implementationName": "qBittorrent",
              "implementation": "QBittorrent",
              "configContract": "QBittorrentSettings",
              "tags": [],
          })

      sonarr_download_clients = api("http://127.0.0.1:8989/api/v3", "GET", "downloadclient", sonarr_api_key)
      if not any(client.get("implementation") == "QBittorrent" for client in sonarr_download_clients):
          api("http://127.0.0.1:8989/api/v3", "POST", "downloadclient", sonarr_api_key, {
              "enable": True,
              "protocol": "torrent",
              "priority": 1,
              "removeCompletedDownloads": True,
              "removeFailedDownloads": True,
              "name": "qBittorrent",
              "fields": [
                  {"name": "host", "value": "127.0.0.1"},
                  {"name": "port", "value": 8080},
                  {"name": "useSsl", "value": False},
                  {"name": "urlBase", "value": ""},
                  {"name": "username", "value": ""},
                  {"name": "password", "value": ""},
                  {"name": "tvCategory", "value": "sonarr"},
                  {"name": "tvImportedCategory", "value": ""},
                  {"name": "recentTvPriority", "value": 0},
                  {"name": "olderTvPriority", "value": 0},
                  {"name": "initialState", "value": 0},
                  {"name": "sequentialOrder", "value": False},
                  {"name": "firstAndLast", "value": False},
                  {"name": "contentLayout", "value": 0},
              ],
              "implementationName": "qBittorrent",
              "implementation": "QBittorrent",
              "configContract": "QBittorrentSettings",
              "tags": [],
          })

      if prowlarr_api_key:
          wait_for_flaresolverr()

          cloudflare_tag_id = ensure_tag(prowlarr_base_url, prowlarr_api_key, "cloudflare")
          indexer_proxies = api(
              prowlarr_base_url,
              "GET",
              "indexerProxy",
              prowlarr_api_key,
          )
          flaresolverr_proxy = next(
              (proxy for proxy in indexer_proxies if proxy.get("implementation") == "FlareSolverr"),
              None,
          )
          if flaresolverr_proxy:
              fields = flaresolverr_proxy.setdefault("fields", [])
              set_field(fields, "host", "http://127.0.0.1:8191/")
              set_field(fields, "requestTimeout", 60)
              tags = set(flaresolverr_proxy.get("tags", []))
              tags.add(cloudflare_tag_id)
              flaresolverr_proxy["tags"] = sorted(tags)
              api(
                  prowlarr_base_url,
                  "PUT",
                  f"indexerProxy/{flaresolverr_proxy['id']}",
                  prowlarr_api_key,
                  flaresolverr_proxy,
              )
          else:
              api(prowlarr_base_url, "POST", "indexerProxy", prowlarr_api_key, {
                  "enable": True,
                  "name": "FlareSolverr",
                  "fields": [
                      {"name": "host", "value": "http://127.0.0.1:8191/"},
                      {"name": "requestTimeout", "value": 60},
                  ],
                  "implementationName": "FlareSolverr",
                  "implementation": "FlareSolverr",
                  "configContract": "FlareSolverrSettings",
                  "tags": [cloudflare_tag_id],
              })

          applications = api(
              prowlarr_base_url,
              "GET",
              "applications",
              prowlarr_api_key,
          )
          if not any(app.get("implementation") == "Radarr" for app in applications):
              api(prowlarr_base_url, "POST", "applications", prowlarr_api_key, {
                  "syncLevel": "fullSync",
                  "enable": True,
                  "name": "Radarr",
                  "fields": [
                      {"name": "prowlarrUrl", "value": "http://127.0.0.1:9696"},
                      {"name": "baseUrl", "value": "http://127.0.0.1:7878"},
                      {"name": "apiKey", "value": radarr_api_key},
                      {"name": "syncCategories", "value": [2000, 2010, 2020, 2030, 2040, 2045, 2050, 2060, 2070, 2080, 2090]},
                      {"name": "syncRejectBlocklistedTorrentHashesWhileGrabbing", "value": False},
                  ],
                  "implementationName": "Radarr",
                  "implementation": "Radarr",
                  "configContract": "RadarrSettings",
                  "tags": [],
              })

          if not any(app.get("implementation") == "Sonarr" for app in applications):
              api(prowlarr_base_url, "POST", "applications", prowlarr_api_key, {
                  "syncLevel": "fullSync",
                  "enable": True,
                  "name": "Sonarr",
                  "fields": [
                      {"name": "prowlarrUrl", "value": "http://127.0.0.1:9696"},
                      {"name": "baseUrl", "value": "http://127.0.0.1:8989"},
                      {"name": "apiKey", "value": sonarr_api_key},
                      {"name": "syncCategories", "value": [5000, 5010, 5020, 5030, 5040, 5045, 5050, 5090]},
                      {"name": "animeSyncCategories", "value": [5070]},
                      {"name": "syncAnimeStandardFormatSearch", "value": True},
                      {"name": "syncRejectBlocklistedTorrentHashesWhileGrabbing", "value": False},
                  ],
                  "implementationName": "Sonarr",
                  "implementation": "Sonarr",
                  "configContract": "SonarrSettings",
                  "tags": [],
              })

      if sync_profiles_changed:
          api(prowlarr_base_url, "POST", "command", prowlarr_api_key,
              {"name": "ApplicationIndexerSync", "forceSync": True})

      standard_definition = ["SDTV", "WEBRip-480p", "WEBDL-480p", "DVD", "Bluray-480p", "Bluray-576p"]
      hd_720p = ["HDTV-720p", "WEBRip-720p", "Bluray-720p", "WEBDL-720p"]
      hd_1080p = ["HDTV-1080p", "WEBRip-1080p", "Bluray-1080p", "WEBDL-1080p"]
      movie_profile = ensure_quality_profile(
          radarr_base_url, radarr_api_key, "Household Movies 1080p",
          standard_definition + hd_720p + hd_1080p,
      )
      ensure_quality_profile(
          radarr_base_url, radarr_api_key, "Household Movies 4K",
          ["WEBRip-2160p", "Bluray-2160p", "WEBDL-2160p"],
      )
      season_pack_id = ensure_season_pack_format(sonarr_api_key)
      tv_profile = ensure_quality_profile(
          sonarr_base_url, sonarr_api_key, "Household TV Season Packs",
          standard_definition + hd_720p, {season_pack_id: 100},
      )
      ensure_root_folder(radarr_base_url, radarr_api_key, "/srv/media/movies")
      ensure_root_folder(sonarr_base_url, sonarr_api_key, "/srv/media/tv")

      for _ in range(60):
          try:
              status = api(seerr_base_url, "GET", "settings/public", "")
              break
          except OSError:
              time.sleep(1)
      else:
          raise RuntimeError("Timed out waiting for Seerr API")

      if not status["initialized"]:
          print("Finish Seerr setup, then restart media-stack-config.service to link the apps.")
      else:
          seerr_api_key = json.loads(jellyseerr_settings.read_text(encoding="utf-8"))["main"]["apiKey"]
          ensure_seerr_server(
              seerr_api_key, "radarr", 7878, "/srv/media/movies", movie_profile,
              "https://movies.${domain}", {"apiKey": radarr_api_key, "minimumAvailability": "released"},
          )
          ensure_seerr_server(
              seerr_api_key, "sonarr", 8989, "/srv/media/tv", tv_profile,
              "https://tv.${domain}", {"apiKey": sonarr_api_key, "enableSeasonFolders": True},
          )
          main = api(seerr_base_url, "GET", "settings/main", seerr_api_key)
          if not main.get("partialRequestsEnabled"):
              api(seerr_base_url, "POST", "settings/main", seerr_api_key, {"partialRequestsEnabled": True})
      PY
    '';
  };
}
