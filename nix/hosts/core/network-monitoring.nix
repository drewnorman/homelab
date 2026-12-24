{
  lib,
  hostMeta,
  domain,
  blackbox,
  mkPanel,
  mkDashboard,
}:

let
  settings = hostMeta.networkMonitoring;
  gateway = hostMeta.gateway;
  localName = "${domain}.";
  publicName = "example.com.";
  selectors = {
    probe = ''job="network-probe"'';
    gateway = ''job="opnsense-node"'';
    snmp = ''job="network-snmp"'';
  };
  switch = settings.switch or { };
  accessPoint = settings.accessPoint or { };
  snmp = import ./network-snmp.nix {
    inherit lib;
    devices = {
      switch = switch // {
        environmentPrefix = "SWITCH";
      };
      access-point = accessPoint // {
        environmentPrefix = "AP";
      };
    };
  };
  snmpEndpoint = "127.0.0.1:9116";

  dnsModule = name: answer: {
    prober = "dns";
    timeout = "5s";
    dns = {
      preferred_ip_protocol = "ip4";
      ip_protocol_fallback = false;
      query_name = name;
      query_type = "A";
      validate_answer_rrs.fail_if_none_matches_regexp = [
        ''(?i)^${lib.escapeRegex name}\s+[0-9]+\s+IN\s+A\s+${answer}$''
      ];
    };
  };
  probeTarget = module: check: target: {
    targets = [ target ];
    labels = {
      inherit check;
      __param_module = module;
    };
  };
  proxyTarget = endpoint: [
    {
      source_labels = [ "__address__" ];
      target_label = "__param_target";
    }
    {
      source_labels = [ "__param_target" ];
      target_label = "instance";
    }
    {
      target_label = "__address__";
      replacement = endpoint;
    }
  ];

  dashboardLink = uid: title: {
    inherit title;
    type = "link";
    url = "/d/${uid}";
    keepTime = true;
  };
  overviewLink = dashboardLink "network-overview" "Network Overview";
  lokiLink = identifier: title: {
    inherit title;
    type = "link";
    keepTime = true;
    url =
      "/explore?schemaVersion=1&panes="
      + lib.strings.escapeURL (
        builtins.toJSON {
          logs = {
            datasource = "loki";
            queries = [
              {
                refId = "A";
                datasource = {
                  type = "loki";
                  uid = "loki";
                };
                expr = ''{job="opnsense",syslog_identifier="${identifier}"}'';
              }
            ];
            range = {
              from = "now-6h";
              to = "now";
            };
          };
        }
      );
  };
  dashboard = uid: title: links: panels: {
    name = "${uid}.json";
    path = mkDashboard uid title panels {
      inherit links;
      tags = [
        "homelab"
        "network"
      ];
    };
  };
  stat =
    id: title: x: w: expr: unit:
    mkPanel id "stat" title
      {
        h = 4;
        y = 0;
        inherit x w;
      }
      expr
      {
        targets = [
          {
            refId = "A";
            inherit expr;
            instant = true;
            range = false;
          }
        ];
        fieldConfig.defaults = {
          inherit unit;
          noValue = "No telemetry";
        };
        options.colorMode = "none";
      };
  status =
    id: title: x: w: expr: good: bad:
    lib.recursiveUpdate (stat id title x w expr "none") {
      fieldConfig.defaults.thresholds = {
        mode = "absolute";
        steps = [
          {
            color = "gray";
            value = null;
          }
        ];
      };
      fieldConfig.defaults.mappings = [
        {
          type = "value";
          options = {
            "0" = {
              text = bad;
              color = "red";
              index = 0;
            };
            "1" = {
              text = good;
              color = "green";
              index = 1;
            };
          };
        }
      ];
      options.colorMode = "value";
    };
  target = refId: legendFormat: expr: { inherit refId legendFormat expr; };
  series =
    id: title: x: y: w: unit: targets:
    mkPanel id "timeseries" title
      {
        h = 8;
        inherit x y w;
      }
      (builtins.head targets).expr
      {
        inherit targets;
        fieldConfig.defaults.unit = unit;
      };
  probe = metric: check: "${metric}{${selectors.probe},check${check}}";
  probeStatus = check: probe "probe_success" ''="${check}"'';
  internet = ''=~"internet-.*"'';
  dns = ''=~"dns-.*"'';
  gatewayMetric = metric: "${metric}{${selectors.gateway}}";
  gatewayInterfaces = builtins.toJSON (settings.gatewayInterfaces or ".+");
  snmpMetric = device: metric: ''${metric}{${selectors.snmp},device="${device}"}'';
  portLabels = [
    {
      source_labels = [ "ifName" ];
      target_label = "port_label";
    }
  ]
  ++ lib.mapAttrsToList (name: label: {
    source_labels = [
      "device"
      "ifName"
    ];
    regex = "switch;${lib.escapeRegex name}";
    target_label = "port_label";
    replacement = label;
  }) (switch.portLabels or { });
  ethernet = device: extra: ''${selectors.snmp},device="${device}"${extra}'';
  ethernetPort =
    selector: metric: "${metric}{${selector}} and on (instance, ifIndex) (ifType{${selector}} == 6)";
  portRate =
    selector: multiplier: metric:
    "${multiplier} * rate(${metric}{${selector}}[5m]) and on (instance, ifIndex) (ifType{${selector}} == 6)";
  portTraffic = selector: legend: [
    (target "A" "${legend} RX" (portRate selector "8" "ifHCInOctets"))
    (target "B" "${legend} TX" (portRate selector "8" "ifHCOutOctets"))
  ];
  selectPort = name: ",ifName=${builtins.toJSON name}";
  # The switch reports its VLAN interfaces as ifType ethernetCsmacd.
  switchPorts = ethernet "switch" '',ifName!~"(?i)vlan-interface.*"'';
  apPorts = ethernet "access-point" (
    lib.optionalString (accessPoint ? uplink) (selectPort accessPoint.uplink)
  );
  apSwitchPort = ethernet "switch" (selectPort switch.apPort);
  apStatusWidth = if switch ? apPort then 6 else 8;
  switchLink = dashboardLink "network-switch" "Managed Switch";
  apLink = dashboardLink "network-ap" "Wireless Access Point";
  internetPanels = firstId: y: [
    (series firstId "Internet round-trip latency from lab-core" 0 y 12 "s" [
      (target "A" "{{check}}"
        ''probe_icmp_duration_seconds{${selectors.probe},check${internet},phase="rtt"} and on (check) (${probe "probe_success" internet} == 1)''
      )
    ])
    (series (firstId + 1) "Internet probes failed over 5 minutes" 12 y 12 "percent" [
      (target "A" "{{check}}" "100 * (1 - avg_over_time(${probe "probe_success" internet}[5m]))")
    ])
  ];
in
{
  inherit dashboardLink snmp snmpEndpoint;

  probeModules = {
    network_tcp = {
      prober = "tcp";
      timeout = "5s";
      tcp = {
        preferred_ip_protocol = "ip4";
        ip_protocol_fallback = false;
      };
    };
    network_ping = {
      prober = "icmp";
      timeout = "5s";
      icmp = {
        preferred_ip_protocol = "ip4";
        ip_protocol_fallback = false;
      };
    };
    network_dns_local = dnsModule localName (lib.escapeRegex hostMeta.ip);
    network_dns_public = dnsModule publicName "[0-9.]+";
  };

  scrapeConfigs = [
    {
      job_name = "network-probe";
      metrics_path = "/probe";
      static_configs = [
        (probeTarget "network_tcp" "gateway" "${gateway}:53")
        (probeTarget "network_ping" "internet-cloudflare" "1.1.1.1")
        (probeTarget "network_ping" "internet-google" "8.8.8.8")
        (probeTarget "network_dns_local" "dns-local" "${gateway}:53")
        (probeTarget "network_dns_public" "dns-public" "${gateway}:53")
      ]
      ++ lib.optional (switch ? address) (probeTarget "network_ping" "switch" switch.address)
      ++ lib.optional (accessPoint ? address) (
        probeTarget "network_ping" "access-point" accessPoint.address
      );
      relabel_configs = proxyTarget blackbox;
    }
  ]
  ++ lib.optional (settings.gatewayExporter or false) {
    job_name = "opnsense-node";
    static_configs = [ { targets = [ "${gateway}:9100" ]; } ];
  }
  ++ lib.optional snmp.enable {
    job_name = "network-snmp";
    metrics_path = "/snmp";
    scrape_interval = "60s";
    scrape_timeout = "20s";
    params.module = [ "interfaces" ];
    static_configs = snmp.targets;
    relabel_configs = proxyTarget snmpEndpoint;
    metric_relabel_configs = portLabels;
  };

  alertRules = lib.optional (settings.alerts or false) ''
    groups:
      - name: household-network
        rules:
          - alert: HouseholdDnsCheckFailed
            expr: ${probe "probe_success" dns} == 0
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Household DNS check {{ $labels.check }} failed from lab-core"
          - alert: HouseholdInternetChecksFailed
            expr: count(${probe "probe_success" internet} == 0) == 2
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Both public IPv4 probes failed from lab-core"
  '';

  dashboards = [
    (dashboard "network-overview" "Network Overview"
      [
        (dashboardLink "network-gateway" "OPNsense Gateway")
        switchLink
        apLink
      ]
      (
        [
          (status 1 "Gateway TCP/53" 0 4 (probeStatus "gateway") "Reachable" "Probe failed")
          (status 2 "Switch ping" 4 3 (probeStatus "switch") "Reachable" "Probe failed")
          (status 3 "AP ping" 7 3 (probeStatus "access-point") "Reachable" "Probe failed")
          (status 4 "Internet · Cloudflare" 10 4 (probeStatus "internet-cloudflare") "Reachable"
            "Probe failed"
          )
          (status 5 "Internet · Google" 14 4 (probeStatus "internet-google") "Reachable" "Probe failed")
          (status 6 "Local DNS" 18 3 (probeStatus "dns-local") "Passed" "Failed")
          (status 7 "Public DNS" 21 3 (probeStatus "dns-public") "Passed" "Failed")
        ]
        ++ internetPanels 8 4
        ++ [
          (series 10 "Household DNS response time from lab-core" 0 12 24 "s" [
            (target "A" "{{check}}"
              "${probe "probe_duration_seconds" dns} and on (check) (${probe "probe_success" dns} == 1)"
            )
          ])
        ]
      )
    )
    (dashboard "network-gateway" "OPNsense Gateway"
      ([
        overviewLink
        (lokiLink "filterlog" "Firewall logs")
        (lokiLink "dnsmasq-dhcp" "DHCP logs")
        {
          type = "link";
          title = "OPNsense System Health";
          url =
            if settings ? gatewayUi then
              "${settings.gatewayUi}/ui/diagnostics/systemhealth"
            else
              "https://docs.opnsense.org/manual/systemhealth.html";
        }
      ])
      (
        [
          (status 1 "Gateway TCP/53" 0 8 (probeStatus "gateway") "Reachable" "Probe failed")
          (status 2 "System metrics" 8 8 (gatewayMetric "up") "Scraping" "Scrape failed")
          (stat 3 "Uptime" 16 8 "time() - ${gatewayMetric "node_boot_time_seconds"}" "s")
          (series 4 "CPU busy" 0 4 12 "percent" [
            (target "A" "CPU busy"
              ''100 * (1 - avg(rate(node_cpu_seconds_total{${selectors.gateway},mode="idle"}[5m])))''
            )
          ])
          (series 5 "Memory" 12 4 12 "bytes" [
            (target "A" "Active" (gatewayMetric "node_memory_active_bytes"))
            (target "B" "Free" (gatewayMetric "node_memory_free_bytes"))
            (target "C" "Total" (gatewayMetric "node_memory_size_bytes"))
          ])
          (series 6 "WAN and VLAN traffic" 0 12 24 "bps" [
            (target "A" "{{device}} RX"
              "8 * rate(node_network_receive_bytes_total{${selectors.gateway},device=~${gatewayInterfaces}}[5m])"
            )
            (target "B" "{{device}} TX"
              "8 * rate(node_network_transmit_bytes_total{${selectors.gateway},device=~${gatewayInterfaces}}[5m])"
            )
          ])
        ]
        ++ internetPanels 7 20
      )
    )
    (dashboard "network-switch" "Managed Switch"
      [ overviewLink apLink ]
      [
        (status 1 "Management ping from lab-core" 0 8 (probeStatus "switch") "Reachable" "Probe failed")
        (status 2 "SNMP" 8 8 (snmpMetric "switch" "up") "Scraping" "Scrape failed")
        (stat 3 "SNMP agent uptime" 16 8 "${snmpMetric "switch" "sysUpTime"} / 100" "s")
        (mkPanel 4 "state-timeline" "Port link state"
          {
            x = 0;
            y = 4;
            w = 12;
            h = 10;
          }
          (ethernetPort switchPorts "ifOperStatus")
          {
            targets = [ (target "A" "{{port_label}}" (ethernetPort switchPorts "ifOperStatus")) ];
            fieldConfig.defaults.mappings = [
              {
                type = "value";
                options = {
                  "1" = {
                    text = "Up";
                    color = "green";
                    index = 0;
                  };
                  "2" = {
                    text = "Down";
                    color = "red";
                    index = 1;
                  };
                  "3" = {
                    text = "Testing";
                    color = "orange";
                    index = 2;
                  };
                  "4" = {
                    text = "Unknown";
                    color = "gray";
                    index = 3;
                  };
                  "5" = {
                    text = "Dormant";
                    color = "gray";
                    index = 4;
                  };
                  "6" = {
                    text = "Not present";
                    color = "gray";
                    index = 5;
                  };
                  "7" = {
                    text = "Lower layer down";
                    color = "orange";
                    index = 6;
                  };
                };
              }
            ];
            fieldConfig.defaults.color = {
              mode = "fixed";
              fixedColor = "gray";
            };
          }
        )
        (series 5 "Negotiated link speed" 12 4 12 "bps" [
          (target "A" "{{port_label}}"
            "1000000 * (${ethernetPort switchPorts "ifHighSpeed"}) and on (instance, ifIndex) (ifOperStatus{${switchPorts}} == 1)"
          )
        ])
        (series 6 "Per-port traffic" 0 14 24 "bps" (portTraffic switchPorts "{{port_label}}"))
        (series 7 "Port errors" 0 22 12 "pps" [
          (target "A" "{{port_label}} RX" (portRate switchPorts "1" "ifInErrors"))
          (target "B" "{{port_label}} TX" (portRate switchPorts "1" "ifOutErrors"))
        ])
        (series 8 "Port discards" 12 22 12 "pps" [
          (target "A" "{{port_label}} RX" (portRate switchPorts "1" "ifInDiscards"))
          (target "B" "{{port_label}} TX" (portRate switchPorts "1" "ifOutDiscards"))
        ])
      ]
    )
    (dashboard "network-ap" "Wireless Access Point" [ overviewLink switchLink ] (
      [
        (status 1 "Management ping from lab-core" 0 apStatusWidth (probeStatus "access-point") "Reachable"
          "Probe failed"
        )
        (status 2 "SNMP" apStatusWidth apStatusWidth (snmpMetric "access-point" "up") "Scraping"
          "Scrape failed"
        )
        (stat 3 "SNMP agent uptime" (
          2 * apStatusWidth
        ) apStatusWidth "${snmpMetric "access-point" "sysUpTime"} / 100" "s")
        (series 4 "AP Ethernet traffic" 0 4 24 "bps" (portTraffic apPorts "{{ifName}}"))
      ]
      ++ lib.optionals (switch ? apPort) [
        (status 5 "Switch port link" 18 apStatusWidth
          "(${ethernetPort apSwitchPort "ifOperStatus"}) == bool 1"
          "Up"
          "Down"
        )
        (series 6 "AP uplink traffic measured at the switch" 0 12 24 "bps" (
          portTraffic apSwitchPort "{{port_label}}"
        ))
      ]
    ))
  ];
}
