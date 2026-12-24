## How to use this image

All examples use the public image. If you've mirrored the repository for your own use, use your mirrored image instead:

- Public image: `dhi.io/icinga2:<tag>`
- Mirrored image: `<your-namespace>/dhi-icinga2:<tag>`

Run `docker login dhi.io` before you pull the images.

This image is the hardened stand-in for `docker.io/icinga/icinga2`. The examples use the `2.16` tag (Debian 13). `2.15`
tags carry the previous Icinga 2 line, and `-alpine` tags (for example `2.16-alpine`) are built on Alpine 3.24. Full
configuration documentation is at https://icinga.com/docs/icinga-2/latest/.

### What's included

- `icinga2`: the daemon and its CLI (`node setup`, `pki`, `api setup`, `feature`, `daemon -C`).
- `monitoring-plugins`: the plugins that the Icinga Template Library's CheckCommands call, plus `check_nscp_api`,
  `check_postgres.pl`, `check_ssl_cert`, `check_mssql_health` and `check_nwc_health`.
- `mail` and `msmtp` (as `sendmail`) for the shipped notification scripts. Not in FIPS tags.
- `dumb-init`, `curl`, `openssl` and `bash`.

The 2.16 entrypoint is the same as the upstream 2.16 image's. `2.15` tags keep the upstream 2.15 `/entrypoint` (see
[2.15 tags](#215-tags)). The default command is `icinga2 daemon`, and the entrypoint runs any command you pass. Runtime
tags run as `icinga` (uid 5665, gid 5665) and listen on port 5665.

## Start an Icinga 2 master

`ICINGA_MASTER=1` makes the entrypoint run `icinga2 node setup --master` on first start. That creates a CA, the node
certificate, the `api` feature and an API user named `root`.

```bash
docker network create icinga
docker run -d --name icinga-master --hostname icinga-master --network icinga \
  -p 5665:5665 -v icinga-master:/data \
  -e ICINGA_MASTER=1 \
  dhi.io/icinga2:2.16
```

The log shows `Node setup completed successfully.` Read the generated API password and query the REST API:

```bash
docker exec icinga-master cat /etc/icinga2/conf.d/api-users.conf
curl -k -u root:<password> https://localhost:5665/v1/status/IcingaApplication
```

The response includes `"node_name":"icinga-master"`. Validate changed configuration with
`docker exec icinga-master icinga2 daemon -C`.

## Common Icinga 2 use cases

### Persist configuration and state in `/data`

All configuration and state live under `/data`, owned by uid 5665. `/etc/icinga2` and
`/var/{cache,lib,log,spool}/icinga2` are symlinks into it. The image does not declare a `VOLUME`; Docker seeds a new,
empty named volume such as `-v icinga-master:/data` from the image's `/data`.

On `2.16` tags, an empty bind mount or persistent volume is not seeded, and the daemon stops with
`Could not compile config files`. Seed a host directory once:

```bash
mkdir -p icinga-data
docker run --rm --user 0:0 --entrypoint cp -v "$PWD/icinga-data:/seed" dhi.io/icinga2:2.16 -a /data/. /seed/
docker run -d --name icinga-bind -v "$PWD/icinga-data:/data" -e ICINGA_MASTER=1 dhi.io/icinga2:2.16
```

On `2.15` tags the entrypoint copies the default configuration from `/data-init` into `/data` on start, so an empty
directory only needs to be writable by uid 5665:

```bash
mkdir -p icinga-data-215
docker run --rm --user 0:0 --entrypoint chown -v "$PWD/icinga-data-215:/data" dhi.io/icinga2:2.15 5665:5665 /data
docker run -d --name icinga-bind-215 -v "$PWD/icinga-data-215:/data" -e ICINGA_MASTER=1 dhi.io/icinga2:2.15
```

Node setup runs only while `/var/lib/icinga2/certs/ca.crt` does not exist. Recreating a container on an existing volume
keeps its certificates and configuration, and the `ICINGA_*` node setup variables are then ignored.

### Add an agent with a ticket

Copy the master's CA certificate and create a ticket for the agent's common name:

```bash
docker cp icinga-master:/var/lib/icinga2/certs/ca.crt icinga-ca.crt
docker exec icinga-master icinga2 pki ticket --cn icinga-agent > icinga-agent.ticket
```

Start the agent. The entrypoint writes `ICINGA_CACERT` and runs `icinga2 node setup` with the zone, parent endpoint and
ticket:

```bash
docker run -d --name icinga-agent --hostname icinga-agent --network icinga \
  -v icinga-agent:/data \
  -e ICINGA_ZONE=icinga-agent \
  -e ICINGA_ENDPOINT=icinga-master,icinga-master,5665 \
  -e ICINGA_CACERT="$(cat icinga-ca.crt)" \
  -e ICINGA_TICKET="$(cat icinga-agent.ticket)" \
  dhi.io/icinga2:2.16
```

The log shows `Received certificate update message for CN 'icinga-agent'`. Check the issuer of the agent certificate:

```bash
docker exec icinga-agent openssl x509 -in /var/lib/icinga2/certs/icinga-agent.crt -noout -issuer
```

The command prints `issuer=CN=Icinga CA`. To check the agent from the master, add its `Endpoint` and `Zone` objects to
the master's configuration, as described in
[Distributed Monitoring](https://icinga.com/docs/icinga-2/latest/doc/06-distributed-monitoring/).

### Node setup environment variables

On first start, the entrypoint turns these `2.16` variables into `icinga2 node setup` arguments; `MSMTPRC` and
`ICINGA_LOG_LEVEL` apply on every start.

- `ICINGA_MASTER`, `ICINGA_ACCEPT_COMMANDS`, `ICINGA_ACCEPT_CONFIG`, `ICINGA_DISABLE_CONFD`: `1` adds the matching flag.
- `ICINGA_CN`, `ICINGA_ZONE`, `ICINGA_ENDPOINT`, `ICINGA_LISTEN`, `ICINGA_TICKET`, `ICINGA_PARENT_HOST`,
  `ICINGA_PARENT_ZONE`: the matching `--cn`, `--zone`, `--endpoint`, `--listen`, `--ticket`, `--parent_host` and
  `--parent_zone` arguments.
- `ICINGA_GLOBAL_ZONES`: comma-separated. Do not repeat `global-templates`, which a master already creates.
- `ICINGA_CACERT`, `ICINGA_TRUSTEDCERT`: certificate PEM, written to the CA path or passed to `--trustedcert`.
- `MSMTPRC`: written to `/var/lib/icinga2/.msmtprc` when that file does not exist yet.

### Send mail notifications

The shipped `mail-host-notification` and `mail-service-notification` commands call `mail`, which hands the message to
msmtp. Write an msmtp configuration that reads the password from a file, and use implicit TLS on port 465:

```bash
cat > msmtprc <<'EOF'
defaults
auth on
tls on
tls_starttls off
allow_from_override off

account default
host smtp.example.com
port 465
from icinga@example.com
user icinga@example.com
passwordeval "cat /run/secrets/smtp-password"
EOF
printf '%s\n' 'change-me' > smtp-password
chmod 0644 smtp-password
```

Pass it with `MSMTPRC`. The entrypoint writes it to `/var/lib/icinga2/.msmtprc` when that file does not exist, so
recreate the master:

```bash
docker rm -f icinga-master
docker run -d --name icinga-master --hostname icinga-master --network icinga \
  -p 5665:5665 -v icinga-master:/data \
  --mount type=bind,source="$PWD/smtp-password",target=/run/secrets/smtp-password,readonly \
  -e MSMTPRC="$(cat msmtprc)" \
  -e ICINGA_MASTER=1 \
  dhi.io/icinga2:2.16
```

The entrypoint writes that file with mode 0644, and msmtp refuses a `password` line unless the file is mode 0600, which
is why the example uses `passwordeval`. A changed `MSMTPRC` is not applied while the file exists; delete
`/var/lib/icinga2/.msmtprc` to rewrite it.

Send a test message:

```bash
echo "Test message from Icinga 2" | docker exec -i icinga-master mail -s "Icinga 2 test" admin@example.com
```

### Run on Kubernetes

Run the pod as uid and gid 5665 with `fsGroup: 5665`. A new persistent volume is empty, so an init container copies the
image's `/data` into it on first start. The copy is skipped when the volume already has a configuration.

```yaml
apiVersion: v1
kind: Service
metadata:
  name: icinga2
spec:
  selector:
    app: icinga2
  ports:
    - name: api
      port: 5665
      targetPort: 5665
---
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: icinga2
spec:
  serviceName: icinga2
  replicas: 1
  selector:
    matchLabels:
      app: icinga2
  template:
    metadata:
      labels:
        app: icinga2
    spec:
      securityContext:
        runAsUser: 5665
        runAsGroup: 5665
        fsGroup: 5665
      initContainers:
        - name: seed-data
          image: dhi.io/icinga2:2.16
          command:
            - /bin/bash
            - -c
            - test -e /seed/etc/icinga2/icinga2.conf || cp -a /data/etc /data/var /seed/
          volumeMounts:
            - name: data
              mountPath: /seed
      containers:
        - name: icinga2
          image: dhi.io/icinga2:2.16
          env:
            - name: ICINGA_MASTER
              value: "1"
          ports:
            - containerPort: 5665
          volumeMounts:
            - name: data
              mountPath: /data
  volumeClaimTemplates:
    - metadata:
        name: data
      spec:
        accessModes: ["ReadWriteOnce"]
        resources:
          requests:
            storage: 1Gi
```

In the `default` namespace with the `cluster.local` DNS domain, the node name and certificate common name are both
`icinga2-0.icinga2.default.svc.cluster.local`. Set `ICINGA_CN` before first start to choose a different name. On `2.15`
tags, leave out the init container: `fsGroup` makes the volume writable, and the entrypoint seeds it from `/data-init`.

### Add packages with a dev variant

Dev tags (for example `2.16-dev`) add a package manager and run as root. Run agents from a dev tag with `--user 5665`:
as root, node setup fails with `Could not open CA certificate file`. On `2.15` dev tags, run any daemon with
`--user 5665`, because as root node setup fails with `Permission denied`.

Use a dev tag as the base when a plugin needs extra packages. For example, `check_mssql_health` needs the Perl
`DBD::Sybase` module:

```dockerfile
FROM dhi.io/icinga2:2.16-dev
RUN apt-get update \
 && apt-get install -y --no-install-recommends libdbd-sybase-perl \
 && rm -rf /var/lib/apt/lists/*
```

```bash
docker build -t my-icinga2:2.16 .
docker run --rm my-icinga2:2.16 /usr/lib/nagios/plugins/check_mssql_health --version
```

The last command prints `check_mssql_health` and its revision as `$Revision: … $`.

## FIPS variants

FIPS tags (for example `2.16-fips`, `2.16-alpine-fips` and `2.15-fips`) use the OpenSSL FIPS provider for Icinga 2's TLS
on the API and cluster port, for the CA, certificates and tickets that `node setup` and `pki` create, and for the check
plugins' TLS and `curl`.

Tools whose cryptography does not go through OpenSSL are not in FIPS tags:

| Not in FIPS tags                            | Reason                                                         | Effect                                                               |
| ------------------------------------------- | -------------------------------------------------------------- | -------------------------------------------------------------------- |
| `mail`, `msmtp` and `sendmail`              | GnuTLS; msmtp computes SASL mechanisms in GNU SASL             | Notification scripts exit 1 with `mail not found in $PATH`.          |
| `ssh` (OpenSSH client)                      | OpenSSH implements its default key exchange and ciphers itself | `check_by_ssh` returns UNKNOWN.                                      |
| Debian only: `check_radius` and radcli      | radcli uses GnuTLS; RADIUS authenticators are MD5              | `check_radius` is removed.                                           |
| 2.15 only: `smbclient` and Perl `Net::SNMP` | Samba uses GnuTLS; Net::SNMP computes SNMPv3 HMACs in Perl     | `check_disk_smb` and `check_nwc_health`'s SNMP mode are unavailable. |

Kerberos (GSSAPI) authentication and `rtmp://` or `rtmpe://` URLs are not covered by the FIPS claim. No default
configuration uses them.

### Send mail from a FIPS tag

Send notifications with curl over implicit TLS (`smtps://`) instead. `--login-options AUTH=PLAIN` is required. Without
it, curl chooses CRAM-MD5 when the server offers it; curl then computes CRAM-MD5 outside the OpenSSL FIPS provider on
Debian tags, and the login fails on Alpine tags. Save this as `curl-mail.conf`, and set the `vars` to your mail server
and sender:

```
object NotificationCommand "curl-smtps-service-notification" {
  command = [ "/bin/bash", "-c", {{{
printf 'From: %s\r\nTo: %s\r\nSubject: [%s] %s on %s is %s\r\n\r\n%s\r\n' \
  "$$MAIL_FROM" "$$MAIL_TO" "$$NOTIFICATION_TYPE" "$$SERVICE_NAME" "$$HOST_NAME" "$$SERVICE_STATE" "$$SERVICE_OUTPUT" |
curl --silent --show-error --ssl-reqd --login-options AUTH=PLAIN \
  --user "$$SMTP_USER:$$(cat "$$SMTP_PASSWORD_FILE")" \
  --mail-from "$$MAIL_FROM" --mail-rcpt "$$MAIL_TO" \
  --upload-file - "$$SMTP_URL"
}}} ]

  env = {
    SMTP_URL = "$smtp_url$"
    SMTP_USER = "$smtp_user$"
    SMTP_PASSWORD_FILE = "$smtp_password_file$"
    MAIL_FROM = "$smtp_from$"
    MAIL_TO = "$user.email$"
    NOTIFICATION_TYPE = "$notification.type$"
    HOST_NAME = "$host.display_name$"
    SERVICE_NAME = "$service.display_name$"
    SERVICE_STATE = "$service.state$"
    SERVICE_OUTPUT = "$service.output$"
  }

  vars.smtp_url = "smtps://smtp.example.com:465"
  vars.smtp_user = "icinga@example.com"
  vars.smtp_password_file = "/run/secrets/smtp-password"
  vars.smtp_from = "icinga@example.com"
}

apply Notification "curl-smtps-icingaadmin" to Service {
  command = "curl-smtps-service-notification"
  user_groups = host.vars.notification.mail.groups
  users = host.vars.notification.mail.users
  assign where host.vars.notification.mail
}
```

Icinga expands `$...$` macros in command strings, so shell variables are written as `$$`. Mount the file and the
password file, then remove the sample `mail-icingaadmin` rules, which would keep calling the missing `mail`:

```bash
docker run -d --name icinga-fips --hostname icinga-fips --network icinga \
  -v icinga-fips:/data \
  --mount type=bind,source="$PWD/curl-mail.conf",target=/data/etc/icinga2/conf.d/curl-mail.conf,readonly \
  --mount type=bind,source="$PWD/smtp-password",target=/run/secrets/smtp-password,readonly \
  -e ICINGA_MASTER=1 \
  dhi.io/icinga2:2.16-fips
docker exec icinga-fips rm /etc/icinga2/conf.d/notifications.conf
docker restart icinga-fips
```

curl verifies the mail server's certificate against `/etc/ssl/certs/ca-certificates.crt`.

## Non-hardened images vs. Docker Hardened Images

The 2.16 tags follow the upstream `icinga/icinga2:2.16.7` image, and the 2.15 tags the `icinga/icinga2:2.15.8` image:
the same entrypoint, variables, `/data` layout, user and port. Differences that can affect a migration:

- `sudo`, `setcap`, `getcap` and `capsh` are not included. CheckCommands that wrap a plugin in `sudo` do not work.
  `check_icmp` and `check_dhcp` keep their file capabilities.
- On Alpine tags, plugins are in `/usr/lib/monitoring-plugins`, with `/usr/lib/nagios/plugins` as a symlink to it.
  Alpine does not package `check_curl`, `check_fping`, `check_game`, `check_host`, `check_ldap`, `check_ldaps`,
  `check_radius` or `check_rta_multi`; use a Debian tag for CheckCommands that call them.

### 2.15 tags

The `2.15` tags build the Go `/entrypoint` used by upstream 2.15.8 from the
[pinned `Icinga/docker-icinga2` source](https://github.com/Icinga/docker-icinga2/tree/f40dfbc36e0c98d5b01c2709857838c14d64f74f/entrypoint).
Its behavior differs from the 2.16 shell entrypoint:

| Behavior                | `2.16` tags                                    | `2.15` tags                                            |
| ----------------------- | ---------------------------------------------- | ------------------------------------------------------ |
| Seeding `/data`         | Docker populates an empty named volume         | As PID 1, copies missing directories from `/data-init` |
| `MSMTPRC`               | Written when set and the file does not exist   | Overwrites the file when set and running as PID 1      |
| `ICINGA_LOG_LEVEL`      | Appends `--log-level` to the `icinga2` command | Ignored                                                |
| Started with no command | Exits 1                                        | Exits 0                                                |
| `docker run --init`     | Node setup and `MSMTPRC` handling still run    | Only the command runs                                  |

## Image variants

Docker Hardened Images come in different variants depending on their intended use. Image variants are identified by
their tag.

- Runtime variants are designed to run your application in production. These images are intended to be used either
  directly or as the FROM image in the final stage of a multi-stage build. These images typically:

  - Run as a nonroot user
  - Do not include a shell or a package manager
  - Contain only the minimal set of libraries needed to run the app

- Build-time variants typically include `dev` in the tag name and are intended for use in the first stage of a
  multi-stage Dockerfile. These images typically:

  - Run as the root user
  - Include a shell and package manager
  - Are used to build or compile applications

- FIPS variants include `fips` in the variant name and tag. They come in both runtime and build-time variants. These
  variants use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure
  cryptographic operations. For example, usage of MD5 fails in FIPS variants.

To view the image variants and get more information about them, select the Tags tab for this repository, and then select
a tag.

## Migrate to a Docker Hardened Image

To migrate your application to a Docker Hardened Image, you must update your Dockerfile. At minimum, you must update the
base image in your existing Dockerfile to a Docker Hardened Image. This and a few other common changes are listed in the
following table of migration notes.

| Item               | Migration note                                                                                                                                                                                                                                                                                                               |
| :----------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Base image         | Replace your base images in your Dockerfile with a Docker Hardened Image.                                                                                                                                                                                                                                                    |
| Package management | Non-dev images, intended for runtime, don't contain package managers. Use package managers only in images with a `dev` tag.                                                                                                                                                                                                  |
| Non-root user      | By default, non-dev images, intended for runtime, run as the nonroot user. Ensure that necessary files and directories are accessible to the nonroot user.                                                                                                                                                                   |
| Multi-stage build  | Utilize images with a `dev` tag for build stages and non-dev images for runtime. For binary executables, use a `static` image for runtime.                                                                                                                                                                                   |
| TLS certificates   | Docker Hardened Images contain standard TLS certificates by default. There is no need to install TLS certificates.                                                                                                                                                                                                           |
| Ports              | Non-dev hardened images run as a nonroot user by default. As a result, applications in these images can't bind to privileged ports (below 1024) when running in Kubernetes or in Docker Engine versions older than 20.10. To avoid issues, configure your application to listen on port 1025 or higher inside the container. |
| Entry point        | Docker Hardened Images may have different entry points than images such as Docker Official Images. Inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.                                                                                                                                  |
| No shell           | By default, non-dev images, intended for runtime, don't contain a shell. Use dev images in build stages to run shell commands and then copy artifacts to the runtime stage.                                                                                                                                                  |

The following steps outline the general migration process.

1. Find hardened images for your app.

   A hardened image may have several variants. Inspect the image tags and find the image variant that meets your needs.

1. Update the base image in your Dockerfile.

   Update the base image in your application's Dockerfile to the hardened image you found in the previous step. For
   framework images, this is typically going to be an image tagged as `dev` because it has the tools needed to install
   packages and dependencies.

1. For multi-stage Dockerfiles, update the runtime image in your Dockerfile.

   To ensure that your final image is as minimal as possible, you should use a multi-stage build. All stages in your
   Dockerfile should use a hardened image. While intermediary stages will typically use images tagged as `dev`, your
   final runtime stage should use a non-dev image variant.

1. Install additional packages

   Docker Hardened Images contain minimal packages in order to reduce the potential attack surface. You may need to
   install additional packages in your Dockerfile. Inspect the image variants to identify which packages are already
   installed.

   Only images tagged as `dev` typically have package managers. You should use a multi-stage Dockerfile to install the
   packages. Install the packages in the build stage that uses a `dev` image. Then, if needed, copy any necessary
   artifacts to the runtime stage that uses a non-dev image.

   For Alpine-based images, you can use `apk` to install packages. For Debian-based images, you can use `apt-get` to
   install packages.

## Troubleshooting migration

The following are common issues that you may encounter during migration.

### General debugging

The hardened images intended for runtime don't contain a shell nor any tools for debugging. The recommended method for
debugging applications built with Docker Hardened Images is to use
[Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to these containers. Docker Debug provides
a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer that only exists
during the debugging session.

### Permissions

By default image variants intended for runtime, run as the nonroot user. Ensure that necessary files and directories are
accessible to the nonroot user. You may need to copy files to different directories or change permissions so your
application running as the nonroot user can access them.

### Privileged ports

Non-dev hardened images run as a nonroot user by default. As a result, applications in these images can't bind to
privileged ports (below 1024) when running in Kubernetes or in Docker Engine versions older than 20.10. To avoid issues,
configure your application to listen on port 1025 or higher inside the container, even if you map it to a lower port on
the host. For example, `docker run -p 80:8080 my-image` will work because the port inside the container is 8080, and
`docker run -p 80:81 my-image` won't work because the port inside the container is 81.

### No shell

By default, image variants intended for runtime don't contain a shell. Use `dev` images in build stages to run shell
commands and then copy any necessary artifacts into the runtime stage. In addition, use Docker Debug to debug containers
with no shell.

### Entry point

Docker Hardened Images may have different entry points than images such as Docker Official Images. Use `docker inspect`
to inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.
