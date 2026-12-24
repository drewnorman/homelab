{
  config,
  lib,
  pkgs,
  hostMeta,
  deployment,
  ...
}:

let
  catTvDiscovery = pkgs.writers.writePython3Bin "cat-tv-discovery" { } (
    lib.removePrefix "#!/usr/bin/env python3\n" (builtins.readFile ../../modules/cat-tv-discovery.py)
  );
  catTvPlaybackStatus = pkgs.writers.writePython3Bin "cat-tv-playback-status" { } (
    lib.removePrefix "#!/usr/bin/env python3\n" (
      builtins.readFile ../../modules/cat-tv-playback-status.py
    )
  );
  catTvKnownHosts = pkgs.writeText "cat-tv-known-hosts" (
    lib.optionalString (
      hostMeta.catTv.hostKey != null
    ) "${hostMeta.catTv.host} ${hostMeta.catTv.hostKey}\n"
  );
  catTvQueueTemplate = ''
    {%- set ns = namespace(birder=[], handsome=[], paul=[], queue=[]) -%}
    {%- for id in [states('sensor.cat_tv_discovery')] + (state_attr('sensor.cat_tv_discovery', 'birder') or []) -%}
      {%- if id | regex_match('^[A-Za-z0-9_-]{11}$') and id not in ns.birder -%}
        {%- set ns.birder = ns.birder + [id] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- for id in state_attr('sensor.cat_tv_discovery', 'handsome') or [] -%}
      {%- if id | regex_match('^[A-Za-z0-9_-]{11}$') and id not in ns.handsome -%}
        {%- set ns.handsome = ns.handsome + [id] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- for id in state_attr('sensor.cat_tv_discovery', 'paul') or [] -%}
      {%- if id | regex_match('^[A-Za-z0-9_-]{11}$') and id not in ns.paul -%}
        {%- set ns.paul = ns.paul + [id] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- set ns.birder = ns.birder if ns.birder else ['ZSkNCbrGsgc'] -%}
    {%- set ns.handsome = ns.handsome if ns.handsome else ['A5JcZT5p240'] -%}
    {%- set ns.paul = ns.paul if ns.paul else ['Iaq44gkMRaU'] -%}
    {%- for index in range(6) -%}
      {%- for source in [ns.birder, ns.handsome, ns.paul] -%}
        {%- if index < source | count and source[index] not in ns.queue -%}
          {%- set ns.queue = ns.queue + [source[index]] -%}
        {%- endif -%}
      {%- endfor -%}
    {%- endfor -%}
    {{- ns.queue | join(',') -}}
  '';
in
{
  sops.secrets.home-assistant-primary-password = {
    sopsFile = ../../secrets/lldap.yaml;
    key = "lldap-user-primary-password";
    owner = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.home-assistant-secondary-password = {
    sopsFile = ../../secrets/lldap.yaml;
    key = "lldap-user-secondary-password";
    owner = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.household-automations = {
    sopsFile = ../../secrets/household-automations.enc;
    format = "binary";
    owner = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.household-status = {
    sopsFile = ../../secrets/household-status.enc;
    format = "binary";
    owner = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.youtube-data-api-key = {
    sopsFile = ../../secrets/youtube.yaml;
    owner = "hass";
    group = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };
  sops.secrets.cat-tv-status-key = {
    sopsFile = ../../secrets/cat-tv-status.yaml;
    owner = "hass";
    group = "hass";
    mode = "0400";
    restartUnits = [ "home-assistant.service" ];
  };

  services.home-assistant = {
    enable = true;
    openFirewall = false;
    extraComponents = [
      "assist_pipeline"
      "assist_satellite"
      "conversation"
      "command_line"
      "default_config"
      "homekit"
      "intent_script"
      "litterrobot"
      "media_source"
      "mobile_app"
      "mqtt"
      "persistent_notification"
      "roborock"
      "rest"
      "script"
      "stream"
      "template"
      "timer"
      "wake_on_lan"
      "wake_word"
      "webostv"
      "wyoming"
    ];
    customComponents = [ pkgs.home-assistant-custom-components.frigate ];
    config = {
      homeassistant = {
        name = "House";
        time_zone = config.time.timeZone;
        unit_system = "us_customary";
      };
      http = {
        server_host = "127.0.0.1";
        server_port = 8123;
        use_x_forwarded_for = true;
        trusted_proxies = [
          "127.0.0.1"
          "::1"
        ];
      };
      mobile_app = { };
      stream = { };
      lovelace.dashboards."household-status" = {
        mode = "yaml";
        filename = "household-status.yaml";
        title = "Household";
        icon = "mdi:home-heart";
        show_in_sidebar = true;
      };
      automation = "!include automations.yaml";
      "automation household" = "!include household-automations.yaml";
      wake_on_lan = { };
      command_line = [
        {
          sensor = {
            name = "Cat TV Discovery";
            unique_id = "cat_tv_discovery";
            command = "${catTvDiscovery}/bin/cat-tv-discovery ${config.sops.secrets.youtube-data-api-key.path}";
            command_timeout = 45;
            scan_interval = 3600;
            value_template = "{{ value_json.latest }}";
            json_attributes = [
              "birder"
              "handsome"
              "paul"
              "titles"
            ];
          };
        }
        {
          sensor = {
            name = "Cat TV Playback";
            unique_id = "cat_tv_playback";
            command = lib.escapeShellArgs [
              "${catTvPlaybackStatus}/bin/cat-tv-playback-status"
              "${pkgs.openssh}/bin/ssh"
              config.sops.secrets.cat-tv-status-key.path
              catTvKnownHosts
              hostMeta.catTv.host
            ];
            command_timeout = 10;
            scan_interval = 15;
            value_template = "{{ value_json.state }}";
            json_attributes = [ "app_id" ];
          };
        }
      ];
      template = [
        {
          sensor = [
            {
              name = "TV playback";
              unique_id = "cat_tv_status";
              icon = "mdi:youtube-tv";
              state = ''
                {%- set tv = states('media_player.lg_webos_tv_50uk6090pua') -%}
                {%- set source = state_attr('media_player.lg_webos_tv_50uk6090pua', 'source') -%}
                {%- if tv == 'off' -%}
                  TV off
                {%- elif tv in ['unavailable', 'unknown'] -%}
                  TV unavailable
                {%- elif is_state('script.cat_tv_control', 'on') -%}
                  Starting video
                {%- elif source == 'YouTube AdFree' -%}
                  {%- set playback = states('sensor.cat_tv_playback') -%}
                  {%- if playback in ['playing', 'paused', 'starting'] -%}
                    {{- playback | title -}}
                  {%- elif playback in ['idle', 'stopped'] -%}
                    YouTube open · {{ playback }}
                  {%- else -%}
                    YouTube open · status unavailable
                  {%- endif -%}
                {%- else -%}
                  TV on · {{ source or 'source unknown' }}
                {%- endif -%}
              '';
            }
            {
              name = "Cat TV last requested";
              unique_id = "cat_tv_last_requested";
              icon = "mdi:video-outline";
              state = ''
                {%- set id = states('input_text.cat_tv_current_video') -%}
                {%- set titles = state_attr('sensor.cat_tv_discovery', 'titles') or {} -%}
                {{- (titles.get(id, id) if id | regex_match('^[A-Za-z0-9_-]{11}$') else 'None') | truncate(200) -}}
              '';
            }
          ];
        }
      ];
      input_text.household_notify_actions = {
        name = "Household mobile notification actions";
        icon = "mdi:cellphone-message";
        max = 255;
      };
      input_text.cat_tv_current_video = {
        name = "Cat TV current video";
        icon = "mdi:cat";
        max = 11;
      };
      timer.house_timer = {
        name = "House Timer";
        duration = "00:10:00";
      };
      script = {
        youtube_preset = {
          alias = "Play YouTube preset";
          icon = "mdi:youtube-tv";
          mode = "restart";
          fields.video_id = {
            name = "YouTube video ID";
            required = true;
            selector.text = { };
          };
          sequence = [
            {
              action = "media_player.turn_on";
              target.entity_id = "media_player.lg_webos_tv_50uk6090pua";
            }
            {
              wait_template = "{{ states('media_player.lg_webos_tv_50uk6090pua') not in ['off', 'unavailable', 'unknown'] }}";
              timeout = "00:00:30";
              continue_on_timeout = false;
            }
            {
              action = "webostv.command";
              target.entity_id = "media_player.lg_webos_tv_50uk6090pua";
              data = {
                command = "system.launcher/launch";
                payload = {
                  id = "youtube.leanback.v4";
                  contentId = "{{ video_id }}";
                };
              };
            }
          ];
        };
        cat_tv = {
          alias = "Cat TV Play";
          icon = "mdi:cat";
          mode = "restart";
          sequence = [
            {
              action = "script.cat_tv_control";
              data.action_choice = "play";
            }
          ];
        };
        cat_tv_next = {
          alias = "Cat TV Next";
          icon = "mdi:skip-next";
          mode = "restart";
          sequence = [
            {
              action = "script.cat_tv_control";
              data.action_choice = "next";
            }
          ];
        };
        cat_tv_shuffle = {
          alias = "Cat TV Shuffle";
          icon = "mdi:shuffle";
          mode = "restart";
          sequence = [
            {
              action = "script.cat_tv_control";
              data.action_choice = "shuffle";
            }
          ];
        };
        cat_tv_control = {
          alias = "Cat TV control";
          mode = "restart";
          sequence = [
            {
              choose = [
                {
                  conditions = "{{ action_choice == 'play' }}";
                  sequence = [
                    {
                      action = "homeassistant.update_entity";
                      target.entity_id = "sensor.cat_tv_discovery";
                      continue_on_error = true;
                    }
                  ];
                }
              ];
            }
            { variables.queue = catTvQueueTemplate; }
            {
              variables.video_id = ''
                {%- set options = queue.split(',') -%}
                {%- set current = states('input_text.cat_tv_current_video') -%}
                {%- if action_choice == 'play' -%}
                  {%- set latest = states('sensor.cat_tv_discovery') -%}
                  {{- latest if latest | regex_match('^[A-Za-z0-9_-]{11}$') else options[0] -}}
                {%- elif action_choice == 'next' -%}
                  {{- options[(options.index(current) + 1) % (options | count)] if current in options else options[0] -}}
                {%- else -%}
                  {%- set other = options | reject('equalto', current) | list -%}
                  {{- (other if other else options) | random -}}
                {%- endif -%}
              '';
            }
            {
              action = "input_text.set_value";
              target.entity_id = "input_text.cat_tv_current_video";
              data.value = "{{ video_id }}";
            }
            {
              action = "script.youtube_preset";
              data.video_id = "{{ video_id }}";
            }
            { delay = "00:00:20"; }
          ];
        };
        household_alert = {
          alias = "Send household alert";
          mode = "parallel";
          max = 10;
          fields = {
            title.name = "Title";
            message.name = "Message";
            url.name = "Open URL";
            tag.name = "Notification tag";
          };
          sequence = [
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ states('input_text.household_notify_actions') in ['', 'unknown', 'unavailable'] }}";
                }
              ];
              "then" = [
                {
                  action = "persistent_notification.create";
                  data = {
                    title = "{{ title }}";
                    message = "{{ message }}";
                    notification_id = "{{ tag }}";
                  };
                }
              ];
            }
            {
              repeat = {
                for_each = "{{ states('input_text.household_notify_actions').split(',') }}";
                sequence = [
                  {
                    "if" = [
                      {
                        condition = "template";
                        value_template = "{{ (repeat.item | trim).startswith('notify.mobile_app_') }}";
                      }
                    ];
                    "then" = [
                      {
                        action = "{{ repeat.item | trim }}";
                        data = {
                          title = "{{ title }}";
                          message = "{{ message }}";
                          data = {
                            url = "{{ url }}";
                            clickAction = "{{ url }}";
                            tag = "{{ tag }}";
                            group = "household-alerts";
                          };
                        };
                      }
                    ];
                  }
                ];
              };
            }
          ];
        };
        start_house_timer = {
          alias = "Start house timer";
          mode = "restart";
          sequence = [
            {
              service = "timer.start";
              target.entity_id = "timer.house_timer";
              data.duration = "00:10:00";
            }
          ];
        };
        stop_house_timer = {
          alias = "Stop house timer";
          mode = "restart";
          sequence = [
            {
              service = "timer.cancel";
              target.entity_id = "timer.house_timer";
            }
          ];
        };
        pause_house_timer = {
          alias = "Pause house timer";
          mode = "restart";
          sequence = [
            {
              service = "timer.pause";
              target.entity_id = "timer.house_timer";
            }
          ];
        };
        resume_house_timer = {
          alias = "Resume house timer";
          mode = "restart";
          sequence = [
            {
              service = "timer.start";
              target.entity_id = "timer.house_timer";
            }
          ];
        };
      };
    };
  };

  systemd.services.home-assistant.preStart = lib.mkAfter ''
    ln -sfn ${config.sops.secrets.household-automations.path} /var/lib/hass/household-automations.yaml
    ln -sfn ${config.sops.secrets.household-status.path} /var/lib/hass/household-status.yaml
    if [ ! -e /var/lib/hass/automations.yaml ] && [ ! -L /var/lib/hass/automations.yaml ]; then
      printf '[]\n' > /var/lib/hass/automations.yaml
    fi
    ${pkgs.python314}/bin/python3 ${../../assets/homeassistant/sync-local-passwords.py} \
      ${config.services.home-assistant.package}/bin/.hass-wrapped \
      ${lib.escapeShellArg deployment.users.primary.username} ${config.sops.secrets.home-assistant-primary-password.path} \
      ${lib.escapeShellArg deployment.users.secondary.username} ${config.sops.secrets.home-assistant-secondary-password.path}
  '';
}
