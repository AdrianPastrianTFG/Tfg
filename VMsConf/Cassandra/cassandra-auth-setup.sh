set -euo pipefail

PASS="$(cat "$CREDENTIALS_DIRECTORY/admin-password")"
# En CQL, una comilla simple dentro de un literal se escribe doblada ('')
PASS_CQL=${PASS//"'"/"''"}

q() { cqlsh "$CASS_HOST" "$CASS_PORT" -u "$1" -p "$2" -e "$3"; }
probe="SELECT release_version FROM system.local"

# Esperar a que Cassandra acepte conexiones, con admin o con el usuario por defecto
connected=""
for i in $(seq 1 60); do
  if q admin "$PASS" "$probe" >/dev/null 2>&1; then connected=admin; break; fi
  if q cassandra cassandra "$probe" >/dev/null 2>&1; then connected=cassandra; break; fi
  sleep 5
done

if [ -z "$connected" ]; then
  echo "Cassandra no responde en $CASS_HOST:$CASS_PORT tras 5 minutos" >&2
  exit 1
fi

# Primer arranque: crear admin y desactivar el usuario por defecto
if [ "$connected" = cassandra ]; then
  q cassandra cassandra "CREATE ROLE IF NOT EXISTS admin WITH PASSWORD = '$PASS_CQL' AND SUPERUSER = true AND LOGIN = true"
  q admin "$PASS" "ALTER ROLE cassandra WITH SUPERUSER = false AND LOGIN = false"
fi

# Replicar system_auth en tantos nodos como indique CASS_AUTH_RF (idempotente)
q admin "$PASS" "ALTER KEYSPACE system_auth WITH replication = {'class': 'NetworkTopologyStrategy', '$CASS_DC': $CASS_AUTH_RF}"
