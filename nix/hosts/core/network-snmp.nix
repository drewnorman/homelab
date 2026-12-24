{ lib, devices }:

let
  # IF-MIB interface identity and 64-bit counters. Walking only these columns
  # keeps the scrape small and works with 2.5 and 10 Gb/s ports.
  index = [
    {
      labelname = "ifIndex";
      type = "gauge";
    }
  ];
  lookup = labelname: oid: {
    inherit labelname oid;
    labels = [ "ifIndex" ];
    type = "DisplayString";
  };
  identity = [
    (lookup "ifName" "1.3.6.1.2.1.31.1.1.1.1")
    (lookup "ifDescr" "1.3.6.1.2.1.2.2.1.2")
  ];
  column = name: type: oid: {
    inherit name type oid;
    help = name;
    indexes = index;
    lookups = identity;
  };
  interface = name: number: column name "gauge" "1.3.6.1.2.1.2.2.1.${toString number}";
  counter = name: number: column name "counter" "1.3.6.1.2.1.2.2.1.${toString number}";
  highCapacity =
    name: type: number:
    column name type "1.3.6.1.2.1.31.1.1.1.${toString number}";
  interfaceMetrics = [
    (interface "ifType" 3)
    (interface "ifOperStatus" 8)
    (counter "ifInDiscards" 13)
    (counter "ifInErrors" 14)
    (counter "ifOutDiscards" 19)
    (counter "ifOutErrors" 20)
    (highCapacity "ifHCInOctets" "counter" 6)
    (highCapacity "ifHCOutOctets" "counter" 10)
    (highCapacity "ifHighSpeed" "gauge" 15)
  ];
  uptime = {
    name = "sysUpTime";
    oid = "1.3.6.1.2.1.1.3";
    type = "gauge";
    help = "Time since the SNMP agent last initialized, in hundredths of a second.";
  };
  enabledDevices = lib.filterAttrs (_: device: device.snmp or false) devices;
  environmentName = device: field: "${device.environmentPrefix}_SNMP_${field}";
in
{
  enable = enabledDevices != { };
  targets = lib.mapAttrsToList (name: device: {
    targets = [ device.address ];
    labels = {
      device = name;
      __param_auth = name;
    };
  }) enabledDevices;
  configuration = {
    auths = lib.mapAttrs (_: device: {
      version = 3;
      security_level = "authPriv";
      auth_protocol = "SHA";
      priv_protocol = "AES";
      username = "\${${environmentName device "USER"}}";
      password = "\${${environmentName device "AUTH_PASSWORD"}}";
      priv_password = "\${${environmentName device "PRIV_PASSWORD"}}";
    }) enabledDevices;
    modules.interfaces = {
      timeout = "2s";
      retries = 1;
      walk = map (metric: metric.oid) interfaceMetrics ++ map (item: item.oid) identity;
      get = [ "${uptime.oid}.0" ];
      metrics = interfaceMetrics ++ [ uptime ];
    };
  };
}
