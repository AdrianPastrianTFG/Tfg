PASS="$(cat "$CREDENTIALS_DIRECTORY/admin-password")"
q() { cqlsh "$CASS_HOST" -u "$1" -p "$2" -e "$3"; }
probe="SELECT release_version FROM system.local"

# Esperar a que Cassandra acepte conexiones
for i in $(seq 1 60); do
  q admin "$PASS" "$probe" >/dev/null 2>&1 && break
  q cassandra cassandra "$probe" >/dev/null 2>&1 && break
  sleep 5
done

# Si admin ya funciona, no hay nada que hacer
if q admin "$PASS" "$probe" >/dev/null 2>&1; then
  exit 0
fi

# Primer arranque: crear admin y desactivar el usuario por defecto
q cassandra cassandra "CREATE ROLE IF NOT EXISTS admin WITH PASSWORD = '$PASS' AND SUPERUSER = true AND LOGIN = true"
q admin "$PASS" "ALTER ROLE cassandra WITH SUPERUSER = false AND LOGIN = false"
