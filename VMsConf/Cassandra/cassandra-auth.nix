{ config, pkgs, ... }:
let
  cfg = config.services.cassandra;

  # Número de nodos con los que replicar system_auth (los usuarios y contraseñas)
  authReplicas = 3;

  # Puerto CQL: si no lo cambias en extraConfig, es el 9042
  port = cfg.extraConfig.native_transport_port or 9042;
in
{
  services.cassandra.extraConfig = {
    authenticator = "PasswordAuthenticator";
    authorizer = "CassandraAuthorizer";
  };

  systemd.services.cassandra-auth-setup = {
    description = "Crear rol administrador de Cassandra";
    wantedBy = [ "multi-user.target" ];
    after = [ "cassandra.service" ];
    requires = [ "cassandra.service" ];
    path = [ cfg.package pkgs.coreutils ];

    environment = {
      CASS_HOST = cfg.rpcAddress;
      CASS_PORT = toString port;
      CASS_DC = "datacenter1";   # SimpleSnitch usa este nombre
      CASS_AUTH_RF = toString authReplicas;
    };

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      LoadCredential = "admin-password:/var/lib/secrets/cassandra-admin";
    };

    script = builtins.readFile ./cassandra-auth-setup.sh;
  };
}
