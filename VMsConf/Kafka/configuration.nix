{ config, pkgs, ... }:

let
  # --- Ajusta estos valores ---
  cassandraHost = "192.168.1.60";   # IP de la VM con Cassandra
  cassandraDc   = "datacenter1";    # datacenter de Cassandra (nodetool status)
  mqttTopic     = "iot/+/telemetry"; # topics MQTT donde publican los dispositivos
  topic         = "iot-readings";   # topic de Kafka intermedio
  keyspace      = "iot";
  table         = "readings";

  connectDir = "/var/lib/kafka-connect";

  # Worker de Kafka Connect (modo standalone)
  workerConfig = pkgs.writeText "connect-worker.properties" ''
    bootstrap.servers=localhost:9092
    key.converter=org.apache.kafka.connect.storage.StringConverter
    value.converter=org.apache.kafka.connect.json.JsonConverter
    value.converter.schemas.enable=false
    offset.storage.file.filename=${connectDir}/connect.offsets
    plugin.path=${connectDir}/plugins
    listeners=http://127.0.0.1:8083
  '';

  # Conector 1: MQTT (Mosquitto local) -> topic de Kafka
  # Se copia el payload tal cual (bytes), sin transformarlo.
  mqttSourceConfig = pkgs.writeText "mqtt-source.properties" ''
    name=mqtt-source
    connector.class=io.lenses.streamreactor.connect.mqtt.source.MqttSourceConnector
    tasks.max=1
    connect.mqtt.hosts=tcp://127.0.0.1:1884
    connect.mqtt.client.id=kafka-connect-mqtt-source
    connect.mqtt.service.quality=1
    connect.mqtt.kcql='INSERT INTO ${topic} SELECT * FROM ${mqttTopic}'
    key.converter=org.apache.kafka.connect.storage.StringConverter
    value.converter=org.apache.kafka.connect.converters.ByteArrayConverter
  '';

  # Conector 2: topic de Kafka -> tabla de Cassandra
  cassandraSinkConfig = pkgs.writeText "cassandra-sink.properties" ''
    name=cassandra-sink
    connector.class=com.datastax.oss.kafka.sink.CassandraSinkConnector
    tasks.max=2
    topics=${topic}
    contactPoints=${cassandraHost}
    port=9042
    loadBalancing.localDc=${cassandraDc}
    topic.${topic}.${keyspace}.${table}.mapping=device_id=value.device_id, ts=value.ts, temperature=value.temperature
  '';
in
{
  imports = [ ./hardware-configuration.nix ];

  # --- Arranque (UEFI) ---
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "kafka-vm";

  # --- Acceso ---
  services.openssh.enable = true;
  users.users.admin = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [ "ssh-ed25519 AAAA... tu-clave" ];
  };

  # --- Mosquitto (broker MQTT al que se conectan los dispositivos) ---
  services.mosquitto = {
    enable = true;
    listeners = [
      # Listener público: los dispositivos IoT, con usuario y contraseña
      {
        address = "0.0.0.0";
        port = 1883;
        users.iot = {
          # Fichero con la contraseña en texto plano (créalo antes de aplicar, ver instrucciones)
          passwordFile = "/etc/mosquitto/iot.pass";
          acl = [ "write iot/#" ];
        };
      }
      # Listener solo local, sin autenticación: lo usa Kafka Connect
      {
        address = "127.0.0.1";
        port = 1884;
        omitPasswordAuth = true;
        settings.allow_anonymous = true;
      }
    ];
  };

  # --- Kafka (KRaft, un solo nodo; solo accesible desde la propia VM) ---
  services.apache-kafka = {
    enable = true;

    # UUID de 22 caracteres. Genera el tuyo con:
    #   nix-shell -p apacheKafka --run "kafka-storage.sh random-uuid"
    clusterId = "REEMPLAZA-CON-TU-ID-22C";
    formatLogDirs = true;   # formatea el almacenamiento la primera vez

    settings = {
      "node.id" = 1;
      "process.roles" = [ "broker" "controller" ];

      "listeners" = [
        "PLAINTEXT://localhost:9092"
        "CONTROLLER://localhost:9093"
      ];
      # Si algún día otros equipos deben conectarse a Kafka: IP real de la VM
      # aquí, escuchar en :9092 arriba y abrir el puerto 9092 en el firewall.
      "advertised.listeners" = [ "PLAINTEXT://localhost:9092" ];

      "controller.quorum.voters" = [ "1@localhost:9093" ];
      "controller.listener.names" = [ "CONTROLLER" ];
      "listener.security.protocol.map" = [
        "PLAINTEXT:PLAINTEXT"
        "CONTROLLER:PLAINTEXT"
      ];

      "log.dirs" = [ "/var/lib/apache-kafka" ];

      # Necesario con un solo broker
      "offsets.topic.replication.factor" = 1;
      "transaction.state.log.replication.factor" = 1;
      "transaction.state.log.min.isr" = 1;

      # Retención de datos en Kafka (7 días); Cassandra guarda el histórico
      "log.retention.hours" = 168;
    };

    # Opcional: limitar memoria del broker
    # jvmOptions = [ "-Xmx1G" "-Xms1G" ];
  };

  # --- Kafka Connect (standalone): MQTT -> Kafka -> Cassandra ---
  users.groups.kafka-connect = { };
  users.users.kafka-connect = {
    isSystemUser = true;
    group = "kafka-connect";
  };

  systemd.tmpfiles.rules = [
    "d ${connectDir}         0755 kafka-connect kafka-connect -"
    # Aquí se copian a mano los conectores (MQTT y Cassandra), ver instrucciones
    "d ${connectDir}/plugins 0755 root          root          -"
  ];

  systemd.services.kafka-connect = {
    description = "Kafka Connect (standalone): MQTT -> Kafka -> Cassandra";
    wantedBy = [ "multi-user.target" ];
    after = [ "apache-kafka.service" "mosquitto.service" "network-online.target" ];
    wants = [ "network-online.target" ];

    environment = {
      KAFKA_HEAP_OPTS = "-Xms512m -Xmx512m";
      KAFKA_LOG4J_OPTS = "-Dlog4j2.configurationFile=${pkgs.apacheKafka}/config/connect-log4j2.properties";
    };

    serviceConfig = {
      ExecStart = "${pkgs.apacheKafka}/bin/connect-standalone.sh ${workerConfig} ${mqttSourceConfig} ${cassandraSinkConfig}";
      User = "kafka-connect";
      Group = "kafka-connect";
      WorkingDirectory = connectDir;
      Restart = "on-failure";
      RestartSec = 10;
    };
  };

  # --- Firewall ---
  # 1883: MQTT (dispositivos IoT). Kafka y el REST de Connect solo escuchan en localhost.
  networking.firewall.allowedTCPPorts = [ 22 1883 ];

  environment.systemPackages = with pkgs; [ apacheKafka jre_headless mosquitto ];

  system.stateVersion = "25.05";   # pon la versión con la que instalaste
}
