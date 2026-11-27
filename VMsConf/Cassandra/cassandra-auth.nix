{ config, pkgs, ... }:
let
  cfg = config.services.cassandra;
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

    environment.CASS_HOST = cfg.rpcAddress;

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      LoadCredential = "admin-password:/var/lib/secrets/cassandra-admin";
    };

    script = builtins.readFile ./cassandra-auth-setup.sh;
  };
}
