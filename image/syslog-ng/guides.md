## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this syslog-ng image

This Docker Hardened syslog-ng image includes:

- `syslog-ng`: the log daemon and the image entry point, `/usr/sbin/syslog-ng`
- `syslog-ng-ctl`: queries and controls the running daemon through its control socket
- `loggen`: sends test messages to a syslog server over UDP, TCP or TLS
- `pdbtool`: tests, merges and converts pattern databases
- `persist-tool`: dumps and edits the persist file, where syslog-ng keeps its read positions
- Modules for files, network syslog, TLS, AMQP, Redis, STOMP, Graphite, HTTP (with `cloud-auth()`), SQL (MySQL,
  PostgreSQL and SQLite), embedded Python, JSON, XML and the other parsers and template functions of the syslog-ng SCL.
  The FIPS tags ship fewer modules; see [FIPS variants](#fips-variants)

The Debian tags own the short tags such as `4`, `4.13` and `4-dev`. Alpine tags carry the distribution in the tag, such
as `4-alpine3.24` and `4-alpine3.24-dev`. In this guide, `<tag>-dev` and `<tag>-fips` stand for the matching `dev` and
FIPS tags.

## Start a syslog-ng image

The image runs `syslog-ng` in the foreground as the nonroot user (UID 65532) with this command:

```text
-F -f /config/syslog-ng.conf --persist-file /var/lib/syslog-ng/syslog-ng.persist
--pidfile=/var/lib/syslog-ng/syslog-ng.pid --control=/var/lib/syslog-ng/syslog-ng.ctl --stderr --no-caps
```

The default configuration, `/config/syslog-ng.conf`, receives syslog on `5514/udp` and framed syslog (RFC 6587 octet
counting) on `6601/tcp`, and writes every message to `/var/log/messages` and, as WELF name-value pairs, to
`/var/log/messages-kv.log`. Port `6514/tcp` is declared, but nothing listens on it until you configure a TLS source; see
[Receive syslog over TLS](#receive-syslog-over-tls). syslog-ng's own messages go to standard error, so `docker logs`
shows them.

The daemon writes only to `/var/log` and to `/var/lib/syslog-ng`, which holds the persist file, the pid file, the
control socket and the default disk-buffer directory. Both are owned by UID 65532. `/config` and the default
configuration are owned by root and are read-only to the daemon.

### Basic usage

```console
$ docker run -d --name syslog-ng \
  -p 5514:5514/udp -p 6601:6601 \
  dhi.io/syslog-ng:<tag>
```

Send a test message over TCP and over UDP with `loggen`, check the daemon, and read the log file:

```console
$ docker exec syslog-ng loggen --inet --stream --syslog-proto --number 1 127.0.0.1 6601
$ docker exec syslog-ng loggen --inet --dgram --number 1 127.0.0.1 5514
$ docker exec syslog-ng syslog-ng-ctl healthcheck
$ docker cp syslog-ng:/var/log/messages .
$ cat messages
```

The TCP source expects framed messages, which `--syslog-proto` sends; an unframed message is dropped with
`Invalid frame header`. `syslog-ng-ctl` reaches the daemon without `-c`, so `syslog-ng-ctl stats` and
`syslog-ng-ctl reload` work the same way.

To receive on the standard syslog ports, publish them onto the container ports: `-p 514:5514/udp -p 601:6601`.

### Use your own configuration

Mount a directory that holds your `syslog-ng.conf` at `/config`. The files must be readable by UID 65532; mode `0644` is
enough. The following `config/syslog-ng.conf` writes one file per sending host and copies every message to the container
log:

```text
@version: 4.13
@include "scl.conf"

source s_network {
  syslog(transport(tcp) port(6601));
  syslog(transport(udp) port(5514));
};

destination d_hosts {
  file("/var/log/hosts/${HOST}.log" create-dirs(yes));
};

destination d_stdout {
  stdout();
};

log {
  source(s_network);
  destination(d_hosts);
  destination(d_stdout);
};
```

Check the file, then start the server with it:

```console
$ docker run --rm -v "$PWD/config:/config:ro" dhi.io/syslog-ng:<tag> --syntax-only -f /config/syslog-ng.conf
$ docker run -d --name syslog-ng \
  -p 5514:5514/udp -p 6601:6601 \
  -v "$PWD/config:/config:ro" \
  dhi.io/syslog-ng:<tag>
```

After you edit the file, apply it with `docker exec syslog-ng syslog-ng-ctl reload`.

The image does not copy a default configuration at start. An empty directory mounted at `/config` leaves no
configuration, and `syslog-ng` exits with `Error opening configuration file`. A new, empty named volume mounted at
`/config` is filled by Docker with the default configuration.

### Keep state and logs

Mount volumes at `/var/lib/syslog-ng` and `/var/log` so the persist file, which records how far each file source has
read, and the log files survive the container. New named volumes take their ownership from the image:

```console
$ docker volume create syslog-ng-state
$ docker volume create syslog-ng-logs
$ docker run -d --name syslog-ng \
  -p 5514:5514/udp -p 6601:6601 \
  -v "$PWD/config:/config:ro" \
  -v syslog-ng-state:/var/lib/syslog-ng \
  -v syslog-ng-logs:/var/log \
  dhi.io/syslog-ng:<tag>
```

Host directories must be writable by UID 65532:

```console
$ mkdir state logs
$ sudo chown 65532:65532 state logs
$ docker run -d --name syslog-ng \
  -p 5514:5514/udp -p 6601:6601 \
  -v "$PWD/config:/config:ro" \
  -v "$PWD/state:/var/lib/syslog-ng" \
  -v "$PWD/logs:/var/log" \
  dhi.io/syslog-ng:<tag>
```

Alternatively, keep your own ownership and run the container as the directories' owner with
`--user "$(id -u):$(id -g)"`. In Kubernetes, set a numeric `runAsUser` and make the volumes writable for that UID.

syslog-ng creates log files with mode `0600`. To change that, set `perm()` and `dir-perm()` on the `file()` destination,
for example `file("/var/log/hosts/${HOST}.log" create-dirs(yes) perm(0640) dir-perm(0750))`.

### Docker Compose

This `compose.yaml` runs the server with the `config` directory from the previous section, and a second service that
sends ten test messages to it once `syslog-ng-ctl healthcheck` reports the server ready:

```yaml
services:
  syslog-ng:
    image: dhi.io/syslog-ng:<tag>
    ports:
      - "5514:5514/udp"
      - "6601:6601/tcp"
    volumes:
      - ./config:/config:ro
      - syslog-ng-state:/var/lib/syslog-ng
      - syslog-ng-logs:/var/log
    healthcheck:
      test: ["CMD", "syslog-ng-ctl", "healthcheck"]
      interval: 5s
      start_period: 5s
      start_interval: 1s
  loggen:
    image: dhi.io/syslog-ng:<tag>
    entrypoint: ["loggen"]
    command: ["--inet", "--stream", "--syslog-proto", "--number", "10", "syslog-ng", "6601"]
    depends_on:
      syslog-ng:
        condition: service_healthy

volumes:
  syslog-ng-state:
  syslog-ng-logs:
```

```console
$ docker compose up -d
$ docker compose logs syslog-ng
```

## Common syslog-ng use cases

### Receive syslog over TLS

Put a certificate and its key in `config/tls`. The key must be readable by UID 65532. For a test, create a self-signed
certificate:

```console
$ mkdir -p config/tls
$ openssl req -x509 -newkey rsa:3072 -nodes -days 30 -subj "/CN=syslog.example.com" \
  -keyout config/tls/server.key -out config/tls/server.crt
$ chmod 0600 config/tls/server.key
$ sudo chown 65532:65532 config/tls/server.key
```

Add a TLS source on port 6514 to `config/syslog-ng.conf`. `peer-verify(optional-untrusted)` accepts clients that send no
certificate:

```text
@version: 4.13
@include "scl.conf"

source s_tls {
  syslog(transport(tls) port(6514)
    tls(
      key-file("/config/tls/server.key")
      cert-file("/config/tls/server.crt")
      peer-verify(optional-untrusted)
    )
  );
};

destination d_messages {
  file("/var/log/messages");
};

log {
  source(s_tls);
  destination(d_messages);
};
```

```console
$ docker run -d --name syslog-ng -p 6514:6514 \
  -v "$PWD/config:/config:ro" \
  dhi.io/syslog-ng:<tag>
$ docker exec syslog-ng loggen --use-ssl --syslog-proto --number 1 127.0.0.1 6514
```

Clients outside the container connect to `localhost:6514`; `openssl s_client -connect localhost:6514` shows the
certificate.

### Set the time zone

The image ships time zone data. Set `TZ` to stamp messages that carry no time zone, such as RFC 3164 messages, with
local time:

```console
$ docker run -d --name syslog-ng -e TZ=Asia/Tokyo \
  -p 5514:5514/udp -p 6601:6601 \
  dhi.io/syslog-ng:<tag>
```

### Build an image with your configuration

The Debian runtime image has no shell, but exec-form `RUN` works on every tag, so a build can check the configuration it
copies in:

```dockerfile
FROM dhi.io/syslog-ng:<tag>
COPY syslog-ng.conf /config/syslog-ng.conf
RUN ["syslog-ng", "--syntax-only", "-f", "/config/syslog-ng.conf"]
```

### Run commands from program() sources and destinations

`program()` sources and destinations run their command with `/bin/sh -c`:

- Debian runtime and FIPS tags have no shell, so the command fails with
  `Child program exited with command not found, stopping the destination.`
- Alpine runtime and FIPS tags include BusyBox as `/bin/sh` with its applets, so `program()` works there.
- All `dev` tags include a shell, so `program()` works there.

On Debian, use a `dev` tag for configurations that use `program()`, or replace them with a `file()`, `network()` or
`unix-stream()` destination that the receiving program reads.

### Use the dev variant

The `dev` tags run as root and add a shell (Bash; `/bin/sh` is dash on Debian and BusyBox on Alpine), the package
manager (`apt` on Debian, `apk` on Alpine) and:

- `update-patterndb`, which merges the pattern databases in `/etc/syslog-ng/patterndb.d` into
  `/var/lib/syslog-ng/patterndb.xml`
- the `network-load-balancer()` and `syslogconf()` configuration blocks. On the runtime and FIPS tags a configuration
  that uses them fails to parse with `syntax error, unexpected LL_IDENTIFIER`

```console
$ docker run --rm --entrypoint /bin/sh dhi.io/syslog-ng:<tag>-dev \
  -c 'update-patterndb && ls -l /var/lib/syslog-ng/patterndb.xml'
```

To run the server from a `dev` tag with the same volumes as the runtime tags, add `--user 65532:65532`.
`syslog-ng-debun` and `syslog-ng-update-virtualenv` are not included in any tag.

### FIPS variants

The FIPS tags, such as `4-fips` and `4-alpine3.24-fips`, ship only the modules whose cryptography runs through the
OpenSSL FIPS provider. They include the core sources and destinations (files, network syslog and TLS), `amqp()`,
`redis()`, `stomp()`, the JSON and XML parsers, and the template and crypto functions. They do not include:

- `http()` and `cloud-auth()`
- `sql()`
- `python()`

A configuration that uses one of them fails to parse with `syntax error, unexpected LL_IDENTIFIER`. Use the non-FIPS
tags for those modules.

On the FIPS tags, TLS sources, TLS destinations and `amqp()` connections are limited to the FIPS-approved configuration
in `/etc/ssl/openssl-fips-tls.cnf`, the default `OPENSSL_CONF`. A peer is refused when it:

- offers only ChaCha20-Poly1305 cipher suites
- uses TLS 1.3 and shares none of the allowed key exchange groups P-256, P-384 and P-521, for example a peer that offers
  only X25519 or X448
- uses TLS 1.2 without the Extended Master Secret extension

A TLS 1.2 peer that sends Extended Master Secret but offers only X25519 or X448 can still connect through a finite-field
DHE suite, such as `DHE-RSA-AES256-GCM-SHA384` with an RSA certificate. If it offers only ECDHE suites, it is refused.

Peers that connected to the non-FIPS tags can be refused after you migrate. For example, RabbitMQ does not send Extended
Master Secret, so an `amqp()` destination on a FIPS tag needs a broker listener that allows TLS 1.3. Configure such
peers for TLS 1.3 with a NIST curve. If you set `ecdh-curve-list()` on a TLS source or destination, it replaces the
shipped curve list for that connection.

`$(md5)` still returns a value on the FIPS tags, because syslog-ng computes it as a non-security digest outside the FIPS
provider. Use `$(sha256)` wherever the digest protects something.

## Non-hardened images vs. Docker Hardened Images

This image replaces the LinuxServer.io image, `lscr.io/linuxserver/syslog-ng`. That image starts syslog-ng through the
s6-overlay init as root, which prepares `/config` and then runs the daemon as UID 911. This image runs the daemon
directly and has no init.

| Item              | LinuxServer.io syslog-ng                                             | Docker Hardened syslog-ng                                                      |
| ----------------- | -------------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| Entry point       | `/init` (s6-overlay)                                                 | `/usr/sbin/syslog-ng`, with the daemon flags as the command                    |
| User              | `abc`, UID 911, set by `PUID` and `PGID`                             | UID 65532 (root on `dev` tags); `PUID` and `PGID` have no effect, use `--user` |
| Configuration     | `/config/syslog-ng.conf`, copied from a default at first start       | `/config/syslog-ng.conf`, built into the image, owned by root                  |
| State files       | Persist, pid and control socket in `/config`                         | Persist, pid and control socket in `/var/lib/syslog-ng`                        |
| Internal messages | `/config/log/current`, or standard output with `LOG_TO_STDOUT`       | Standard error, shown by `docker logs`; `LOG_TO_STDOUT` has no effect          |
| `program()`       | Works                                                                | Works on Alpine and `dev` tags; fails on Debian runtime and FIPS tags          |
| Helper scripts    | `update-patterndb`, `syslog-ng-debun`, `syslog-ng-update-virtualenv` | `update-patterndb` on `dev` tags only                                          |

### Migrate a LinuxServer.io deployment

A LinuxServer.io `/config` directory holds the configuration and the state together, owned by UID 911. Here it is
`./lsio-config`. Its `syslog-ng.conf` is mode `0644`, so this image can read it in place, and its `@version: 4.2` line
keeps working.

Copy the persist file into a state volume once and give it to UID 65532. This uses a `dev` tag, which runs as root and
has a shell:

```console
$ docker volume create syslog-ng-state
$ docker run --rm --entrypoint /bin/sh \
  -v "$PWD/lsio-config:/lsio:ro" \
  -v syslog-ng-state:/var/lib/syslog-ng \
  dhi.io/syslog-ng:<tag>-dev \
  -c 'cp /lsio/syslog-ng.persist /var/lib/syslog-ng/ && chown 65532:65532 /var/lib/syslog-ng/syslog-ng.persist'
```

Then mount the LinuxServer.io directory read-only at `/config`:

```console
$ docker run -d --name syslog-ng \
  -p 5514:5514/udp -p 6601:6601 \
  -v "$PWD/lsio-config:/config:ro" \
  -v syslog-ng-state:/var/lib/syslog-ng \
  -v syslog-ng-logs:/var/log \
  dhi.io/syslog-ng:<tag>
```

The persist file format is unchanged, so file sources continue from where the LinuxServer.io container stopped instead
of reading their files again. If you mounted a host directory at `/var/log`, `chown -R 65532:65532` it.

To keep the single-directory layout instead, run as the directory's owner and pass the LinuxServer.io flags. This gives
the daemon write access to the directory that holds its configuration, so use it only for compatibility. The default
configuration writes to `/var/log`, which the image owns as UID 65532, so mount a log directory owned by UID 911. The
`syslog-ng-logs` volume from the previous example is owned by UID 65532 and cannot be reused here.

```console
$ mkdir -p lsio-logs
$ sudo chown 911:911 lsio-logs
$ docker run -d --name syslog-ng --user 911:911 \
  -p 5514:5514/udp -p 6601:6601 \
  -v "$PWD/lsio-config:/config" \
  -v "$PWD/lsio-logs:/var/log" \
  dhi.io/syslog-ng:<tag> \
  -F -f /config/syslog-ng.conf --persist-file /config/syslog-ng.persist \
  --pidfile=/config/syslog-ng.pid --control=/config/syslog-ng.ctl --stderr --no-caps
```

With this layout, pass the socket to the control tool:
`docker exec syslog-ng syslog-ng-ctl healthcheck -c /config/syslog-ng.ctl`.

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
  cryptographic operations.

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
