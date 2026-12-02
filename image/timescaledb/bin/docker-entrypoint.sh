#!/usr/bin/env bash
set -Eeu -o pipefail

# As upstream: a leading flag is a server option, and any other command runs as
# given without initializing a cluster.
case "${1:-}" in
-*) set -- postgres "$@" ;;
esac
if [ "${1:-}" != "postgres" ]; then
	exec "$@"
fi
# As upstream: server options that print and exit skip initialization.
for arg in "$@"; do
	case "$arg" in
	-'?' | --help | --describe-config | -V | --version) exec "$@" ;;
	esac
done

# Reexec as the postgres user if running as root.
if [ "$(id -u)" -eq 0 ]; then
	echo "ENTRYPOINT: Dropping root..."
	exec gosu postgres docker-entrypoint.sh "$@"
fi

# Upstream sets Cmd to postgres. Drop that token so the invocations below
# receive only extra server arguments.
if [ "${1:-}" = "postgres" ]; then
	shift
fi

file_env() {
	local var="$1"
	local fileVar="${var}_FILE"
	local default="${2:-}"

	if [ -n "${!var:-}" ] && [ -n "${!fileVar:-}" ]; then
		cat >&2 <<-EOE
			ERROR: Both ${var} and ${fileVar} are set, but they are mutually exclusive options.
		EOE
		exit 1
	fi

	local value="$default"
	if [ -n "${!fileVar:-}" ]; then
		value="$(< "${!fileVar}")"
	elif [ -n "${!var:-}" ]; then
		value="${!var}"
	fi
	export "$var"="$value"
	unset "$fileVar"
}

docker_process_init_files() {
	local f
	for f; do
		case "$f" in
			*.sh)
				if [ -x "$f" ]; then
					echo "ENTRYPOINT: running $f"
					"$f"
				else
					echo "ENTRYPOINT: sourcing $f"
					# shellcheck disable=SC1090
					. "$f"
				fi
				;;
			*.sql)
				echo "ENTRYPOINT: running $f"
				psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" --no-password --no-psqlrc -f "$f"
				;;
			*.sql.gz)
				echo "ENTRYPOINT: running $f"
				gzip -dc "$f" | psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" --no-password --no-psqlrc
				;;
			*)
				echo "ENTRYPOINT: ignoring $f"
				;;
		esac
	done
}

file_env 'POSTGRES_USER' 'postgres'
file_env 'POSTGRES_PASSWORD'
file_env 'POSTGRES_DB' "$POSTGRES_USER"
file_env 'POSTGRES_INITDB_ARGS'

# Initialize the database if it doesn't already exist.
if [ ! -s "$PGDATA/PG_VERSION" ]; then
	echo "ENTRYPOINT: Initializing database..."

	# Prevent insecure configurations.
	case "${POSTGRES_HOST_AUTH_METHOD:-}" in
		md5|scram-sha-256|'')
			if [ -z "$POSTGRES_PASSWORD" ]; then
				cat >&2 <<-EOE
					ERROR: Database is uninitialized and the superuser password is not specified.
					       POSTGRES_PASSWORD or POSTGRES_PASSWORD_FILE must be set to a non-empty value.
				EOE
				exit 1
			fi
			;;
		trust|password)
			cat >&2 <<-EOE
				ERROR: POSTGRES_HOST_AUTH_METHOD=${POSTGRES_HOST_AUTH_METHOD} is not allowed, as it would result
				       in an insecure configuration. Refer to the PostgreSQL documentation for more information:
				       https://www.postgresql.org/docs/${PG_MAJOR}/auth-${POSTGRES_HOST_AUTH_METHOD}.html
			EOE
			exit 1
			;;
		*)
			cat >&2 <<-EOE
				ERROR: POSTGRES_HOST_AUTH_METHOD=${POSTGRES_HOST_AUTH_METHOD} is an invalid value. Valid values are
				       one of "md5" or "scram-sha-256". Refer to the PostgreSQL documentation for more information:
				       https://www.postgresql.org/docs/${PG_MAJOR}/auth-password.html
			EOE
			exit 1
			;;
	esac

	if [ -n "${POSTGRES_INITDB_WALDIR:-}" ]; then
		postgres_initdb_waldir_args='--waldir '"$POSTGRES_INITDB_WALDIR"''
	fi

	# --pwfile refuses to handle a properly-empty file (hence the "\n"): https://github.com/docker-library/postgres/issues/1025.
	eval 'initdb --username="${POSTGRES_USER}" --pwfile=<(printf "%s\n" "$POSTGRES_PASSWORD") '"${postgres_initdb_waldir_args:-}"' '"${POSTGRES_INITDB_ARGS}"''

	# The postgres package sample does not preload TimescaleDB. Set it before any server start.
	printf '\nshared_preload_libraries = '\''timescaledb'\''\n' >> "$PGDATA/postgresql.conf"

	# Allow remote hosts to connect with the POSTGRES_HOST_AUTH_METHOD, using the default value if unset.
	default_auth="$(postgres -C password_encryption "$@")"
	printf '\nhost all all all %s\n' "${POSTGRES_HOST_AUTH_METHOD:-$default_auth}" \
		>> "$PGDATA/pg_hba.conf"

	export PGUSER="${POSTGRES_USER}"
	export PGPASSWORD="${POSTGRES_PASSWORD}"

	# As upstream: pass the server arguments to the init server too, quoted for
	# pg_ctl, keep it on the socket only, and on the port the init clients use.
	pg_ctl -D "$PGDATA" -o "$(printf '%q ' "$@" -c listen_addresses= -p "${PGPORT:-5432}")" -w start

	if [ "$POSTGRES_DB" != 'postgres' ]; then
		createdb --no-password "$POSTGRES_DB"
	fi

	shopt -s nullglob
	docker_process_init_files /docker-entrypoint-initdb.d/*
	shopt -u nullglob

	pg_ctl -D "$PGDATA" -m fast -w stop
	unset PGUSER
	unset PGPASSWORD
fi

echo "ENTRYPOINT: Starting database..."
exec postgres "$@"
