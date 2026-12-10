## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/adguard-home:<tag>`
- Mirrored image: `<your-namespace>/dhi-adguard-home:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

AdGuard Home is a DNS server that blocks ads and trackers for every device on your network, with a web interface for
configuration. The image keeps upstream's entrypoint, default command, and paths: the configuration file is
`/opt/adguardhome/conf/AdGuardHome.yaml` and the data directory is `/opt/adguardhome/work`. For configuration and
features, see the [AdGuard Home wiki](https://github.com/AdguardTeam/AdGuardHome/wiki).

In the examples, replace `<tag>` with a runtime tag, such as `1` (Debian) or `1-alpine` (Alpine). `<tag>-compat` and
`<tag>-dev` then name the matching `-compat` and `-dev` tags, for example `1-alpine-compat` and `1-alpine-dev`.

## Start an AdGuard Home container

Runtime tags run as the nonroot user (UID 65532, GID 65532). AdGuard Home only allows its first launch, when no
configuration file exists yet, as root. On a runtime tag, that launch exits with:

```text
this is the first launch of adguard home; you must run it as administrator.
```

Choose one of these ways to start:

- Write a configuration file first, then run a runtime tag. This is upstream's method for running without superuser
  rights.
- Run the setup wizard on a `-compat` tag. `-compat` tags run as root, like the upstream image, and you can keep using
  them.

### Run a runtime tag with a pre-seeded configuration

Generate a bcrypt hash of the password for the web interface. Replace `<password>` with your password:

```bash
docker run --rm --entrypoint htpasswd dhi.io/httpd:2 -B -C 10 -n -b admin '<password>'
```

The command prints `admin:` followed by the hash, for example `admin:$2y$10$...`. Copy the part after `admin:`.

Create the directories and a minimal configuration file. Replace `<bcrypt-hash>` with the hash:

```bash
mkdir -p adguard/conf adguard/work
cat > adguard/conf/AdGuardHome.yaml <<'EOF'
http:
  address: 0.0.0.0:3000
users:
  - name: admin
    password: <bcrypt-hash>
dns:
  bind_hosts:
    - 0.0.0.0
  port: 53
user_rules:
  - '||ads.example.com^'
log:
  enabled: true
schema_version: 35
EOF
```

AdGuard Home uses its defaults for every setting the file omits and writes the complete configuration back to the file
at startup. The `user_rules` entry blocks `ads.example.com` so that you can check filtering below.

AdGuard Home writes to both directories, so they must belong to UID 65532. Change their owner with the matching `-dev`
tag, which runs as root:

```bash
docker run --rm --user 0 --entrypoint chown \
  -v "$PWD/adguard/conf:/opt/adguardhome/conf" \
  -v "$PWD/adguard/work:/opt/adguardhome/work" \
  dhi.io/adguard-home:<tag>-dev -R 65532:65532 /opt/adguardhome/conf /opt/adguardhome/work
```

Start AdGuard Home:

```bash
docker run -d --name adguardhome \
  -p 53:53/tcp -p 53:53/udp -p 3000:3000/tcp \
  -v "$PWD/adguard/conf:/opt/adguardhome/conf" \
  -v "$PWD/adguard/work:/opt/adguardhome/work" \
  dhi.io/adguard-home:<tag>
```

Check that the blocked name resolves to `0.0.0.0` and that the API accepts your password:

```bash
dig @127.0.0.1 ads.example.com +short
curl -s -u 'admin:<password>' http://localhost:3000/control/status
```

Open the web interface at `http://localhost:3000` and sign in as `admin`.

### Run the setup wizard with a `-compat` tag

```bash
docker run -d --name adguardhome \
  -p 53:53/tcp -p 53:53/udp -p 3000:3000/tcp \
  -e ADGUARD_HOME_DEFAULT_WEB_PORT=3000 \
  -v adguard-conf:/opt/adguardhome/conf \
  -v adguard-work:/opt/adguardhome/work \
  dhi.io/adguard-home:<tag>-compat
```

Open `http://localhost:3000` to complete the wizard. `ADGUARD_HOME_DEFAULT_WEB_PORT` sets the web interface port that
the wizard suggests. Upstream's default is 80; setting it to `3000` keeps the web interface on the port published above.

### Move root-owned state to a runtime tag

A `-compat` tag, and the upstream `adguard/adguardhome` image, run as root and leave `AdGuardHome.yaml` and the files in
`work/data` owned by root with mode `0600` or `0700`. A runtime tag can't read them and exits with:

```text
failed to parse configuration file err="open /opt/adguardhome/conf/AdGuardHome.yaml: permission denied"
```

To switch, stop the container, change the owner of the state once, and start a runtime tag on the same volumes:

```bash
docker stop adguardhome && docker rm adguardhome
docker run --rm --user 0 --entrypoint chown \
  -v adguard-conf:/opt/adguardhome/conf \
  -v adguard-work:/opt/adguardhome/work \
  dhi.io/adguard-home:<tag>-dev -R 65532:65532 /opt/adguardhome/conf /opt/adguardhome/work
docker run -d --name adguardhome \
  -p 53:53/tcp -p 53:53/udp -p 3000:3000/tcp \
  -v adguard-conf:/opt/adguardhome/conf \
  -v adguard-work:/opt/adguardhome/work \
  dhi.io/adguard-home:<tag>
```

The upstream image uses the same two container paths, so for upstream state replace `adguard-conf` and `adguard-work`
with your existing volumes or host directories.

### Override the command on a runtime tag

The default command is `--no-check-update -c /opt/adguardhome/conf/AdGuardHome.yaml -w /opt/adguardhome/work`. If you
override it on a runtime tag, keep `-c` and `-w` with these values. Without `-w`, AdGuard Home puts its data next to the
binary in `/opt/adguardhome`, which UID 65532 can't write, and exits with
`mkdir /opt/adguardhome/data: permission denied`. Without `-c`, it doesn't find the configuration file and exits as a
first launch. `-compat` tags keep upstream's defaults when these flags are omitted.

## Run on Kubernetes

Reconcile manifests with these image facts:

- Runtime tags run as UID 65532 and GID 65532. Use `runAsUser: 65532` and `runAsGroup: 65532`.
- Mount writable volumes at `/opt/adguardhome/conf` and `/opt/adguardhome/work`. AdGuard Home rewrites
  `AdGuardHome.yaml` through a temporary file in the same directory, so it exits when `/opt/adguardhome/conf` is
  read-only. Don't mount a ConfigMap there directly; copy the file into the volume with an init container instead.
- Volumes must be writable by UID 65532. Use `fsGroup: 65532`, or, for state created as root, run the `chown` command
  shown above in an init container that uses the `-dev` tag with `runAsUser: 0`.
- Docker lets the nonroot user bind ports 53, 80, and 443 because it sets `net.ipv4.ip_unprivileged_port_start=0` in the
  container's network namespace. Kubernetes doesn't do this by default. Set that sysctl in the pod's `securityContext`,
  or set `dns.port` and the port in `http.address` to 1024 or higher in `AdGuardHome.yaml` and map the standard ports in
  your Service.

## Non-hardened images vs. Docker Hardened Images

The entrypoint, default command, working directory, and exposed ports are the same as in `adguard/adguardhome`. The
differences are:

- **User.** Runtime tags run as UID 65532, so first launch needs a pre-seeded configuration or a `-compat` tag, and
  root-owned state needs the one-time `chown` described above. `-compat` and `-dev` tags run as root, like upstream.
- **Self-update.** Self-update is disabled. The web interface never offers an update, and `/control/version.json`
  reports `{"disabled":true}`. `docker run --rm dhi.io/adguard-home:1-compat --update` exits with
  `self-update is disabled in this build; update the package or image instead`. On a runtime tag, `--update` replaces
  the default command, so it needs a readable configuration: mount the configured volume and pass
  `-c /opt/adguardhome/conf/AdGuardHome.yaml` (usually with `-w /opt/adguardhome/work`). Without a configuration file,
  it stops at the first-launch check instead. To update, pull a newer tag and recreate the container with the same
  volumes.
- **Ownership and capabilities.** `/opt/adguardhome/conf` and `/opt/adguardhome/work` belong to UID 65532 instead of
  upstream's 65534. `/opt/adguardhome` and the binary belong to root, and the binary has no `cap_net_bind_service` file
  capability.
- **Shell and tools.** Runtime and `-compat` tags have no shell and no package manager. They also lack the `arp`, `ip`,
  and `ps` commands that AdGuard Home can call, so the DHCP settings page can't detect the gateway automatically. Client
  names still come from `/proc/net/arp`. Alpine `-dev` tags add BusyBox (`sh`, `arp`, `ip`, `grep`, `ps`), `bash`, and
  `apk`. Debian `-dev` tags add `bash`, `apt`, and `grep`.
- **DHCP and profiling.** Both are disabled by default (`dhcp.enabled` and `http.pprof.enabled` are `false` in
  `AdGuardHome.yaml`). The image declares 67/udp, 68/udp and 6060/tcp like upstream, but nothing listens on them until
  you enable these features. When enabled, the DHCP server listens on 67/udp and replies to clients on 68/udp, and needs
  `--network host`, as upstream documents. The profiling server listens on `127.0.0.1` at `http.pprof.port` (6060), so
  publishing that port doesn't reach it. DHCP isn't covered by this image's tests.
- **Platforms.** This image ships `linux/amd64` and `linux/arm64` only. Upstream also publishes `linux/386`,
  `linux/arm/v6`, `linux/arm/v7`, and `linux/ppc64le`.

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
