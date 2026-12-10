## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/icingaweb2:2`
- Mirrored image: `<your-namespace>/dhi-icingaweb2:2`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start an Icinga Web 2 image

[Icinga Web 2](https://icinga.com/docs/icinga-web/latest/) is the web interface of the Icinga monitoring stack. This
image is the Docker Hardened Image for the application published as `icinga/icingaweb2`, built from
[Icinga/docker-icingaweb2](https://github.com/Icinga/docker-icingaweb2), and ships the same set of modules.

The 2.14 and 2.13 release lines are published for Debian 13 and Alpine 3.24, with the tags `2` and `2.14` for 2.14 and
`2.13` for 2.13. Alpine images add `alpine` to the tag, such as `2-alpine` or `2.13-alpine`.

The entrypoint is upstream's `/entrypoint`. When it runs as the container's main process, it writes the `icingaweb.*`
environment variables to `.ini` files in `/data/etc/icingaweb2`, enables the listed modules, imports the database schema
into an empty database, and creates the listed users. It then runs the command. The default command,
`/usr/local/bin/icingaweb2-start`, runs PHP-FPM and nginx, which serve Icinga Web 2 at `/` on port 8080. The process
runs as user `nonroot` (UID and GID 65532). Mount a volume at `/data` to keep the configuration. The image does not
include a database server.

### Run Icinga Web 2 with MariaDB

Save this as `compose.yaml`:

```yaml
services:
  mariadb:
    image: mariadb:11
    restart: unless-stopped
    environment:
      MARIADB_ROOT_PASSWORD: example-root
      MARIADB_DATABASE: icingaweb
      MARIADB_USER: icingaweb
      MARIADB_PASSWORD: example-db
    volumes:
      - mariadb-data:/var/lib/mysql
    healthcheck:
      test: ["CMD", "healthcheck.sh", "--connect", "--innodb_initialized"]
      interval: 5s
      timeout: 5s
      retries: 30
      start_period: 20s

  icingaweb2:
    image: dhi.io/icingaweb2:2
    restart: unless-stopped
    depends_on:
      mariadb:
        condition: service_healthy
    ports:
      - "8080:8080"
    environment:
      icingaweb.resources.icingaweb_db.type: db
      icingaweb.resources.icingaweb_db.db: mysql
      icingaweb.resources.icingaweb_db.host: mariadb
      icingaweb.resources.icingaweb_db.dbname: icingaweb
      icingaweb.resources.icingaweb_db.username: icingaweb
      icingaweb.resources.icingaweb_db.password: example-db
      icingaweb.resources.icingaweb_db.charset: utf8mb4
      icingaweb.config.global.config_backend: db
      icingaweb.config.global.config_resource: icingaweb_db
      icingaweb.authentication.icingaweb2.backend: db
      icingaweb.authentication.icingaweb2.resource: icingaweb_db
      icingaweb.groups.icingaweb2.backend: db
      icingaweb.groups.icingaweb2.resource: icingaweb_db
      icingaweb.passwords.icingaweb2.icingaadmin: example-admin
      icingaweb.roles.Administrators.users: icingaadmin
      icingaweb.roles.Administrators.permissions: "*"
    volumes:
      - icingaweb-data:/data

volumes:
  mariadb-data:
  icingaweb-data:
```

From the directory that contains `compose.yaml`:

```bash
docker compose up -d
```

When `docker compose logs icingaweb2` shows `NOTICE: ready to handle connections`, open http://localhost:8080 and sign
in as `icingaadmin` with password `example-admin`.

### Environment variables

The entrypoint reads the same variables as the upstream image. For the full description, see the
[docker-icingaweb2 README](https://github.com/Icinga/docker-icingaweb2#environment-variables), and for the options each
file accepts, the
[Icinga Web 2 configuration documentation](https://icinga.com/docs/icinga-web/latest/doc/03-Configuration/).

| Variable                               | Description                                                                                                                                                                                     | Default | Required |
| -------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------- | -------- |
| `icingaweb.<file>.<section>.<option>`  | Sets `<option>` in `[<section>]` of `/data/etc/icingaweb2/<file>.ini`. Extra parts become subdirectories: `icingaweb.modules.director.config.db.resource` writes `modules/director/config.ini`. | None    | No       |
| `icingaweb.enabledModules`             | Comma-separated list of the only modules to enable. Modules not in the list are disabled. When unset, the enabled modules do not change.                                                        | None    | No       |
| `icingaweb.passwords.<backend>.<user>` | Creates `<user>` in the database authentication backend `<backend>`, or resets the password if the user exists.                                                                                 | None    | No       |
| `ICINGAWEB_SERIALIZER_COMPAT`          | `1` keeps the old `.ini` serializer and logs a warning for every value that Icinga Web 2.15 would read differently. `0` lets Icinga Web 2 write the files.                                      | `1`     | No       |

### Use the setup wizard instead

Without `icingaweb.*` variables, configure Icinga Web 2 in the browser. Create a setup token in the volume:

```bash
docker run --rm -v icingaweb-data:/data dhi.io/icingaweb2:2 icingacli setup token create
```

The last line of the output is `The newly generated setup token is: ` followed by the token. Start the web server with
the same volume, open http://localhost:8080/setup, and enter the token. The wizard stores the configuration in
`/data/etc/icingaweb2`.

```bash
docker run -d --name icingaweb2 -p 8080:8080 -v icingaweb-data:/data dhi.io/icingaweb2:2
```

## Common Icinga Web 2 use cases

### Enable a module and run its daemon

Modules that do background work run their daemon in a second container from the same image, with the same `/data`
volume. This example enables Icinga Director in the Compose setup above. Create its database:

```bash
docker compose exec mariadb mariadb -uroot -pexample-root -e "CREATE DATABASE director CHARACTER SET utf8mb4; GRANT ALL ON director.* TO icingaweb;"
```

Add these variables to the `icingaweb2` service:

```yaml
      icingaweb.enabledModules: director
      icingaweb.resources.director_db.type: db
      icingaweb.resources.director_db.db: mysql
      icingaweb.resources.director_db.host: mariadb
      icingaweb.resources.director_db.dbname: director
      icingaweb.resources.director_db.username: icingaweb
      icingaweb.resources.director_db.password: example-db
      icingaweb.resources.director_db.charset: utf8mb4
      icingaweb.modules.director.config.db.resource: director_db
```

Recreate the `icingaweb2` container, which enables the module when it starts:

```bash
docker compose up -d icingaweb2
```

When `docker compose logs icingaweb2` shows `NOTICE: ready to handle connections` again, create the Director schema:

```bash
docker compose exec icingaweb2 icingacli director migration run
```

Then add the daemon service:

```yaml
  director:
    image: dhi.io/icingaweb2:2
    restart: unless-stopped
    depends_on:
      - icingaweb2
    command: ["icingacli", "director", "daemon", "run"]
    volumes:
      - icingaweb-data:/data
```

Start it:

```bash
docker compose up -d director
```

Start the daemon only after the `icingaweb2` container is ready. Both containers run the entrypoint on the same `/data`
volume, and when they start together on a new volume, the `icingaweb2` container can exit during its database setup. The
daemon container reads the configuration from the volume and needs no `icingaweb.*` variables. The entrypoint rewrites
every `.ini` file that its variables name, so a container with only some of the variables removes the other sections and
options from those files.

Enabling a module doesn't set it up. Other modules with daemons, such as x509, vspheredb, reporting, and notifications,
first need their own database, resource, and module configuration, as described in each module's documentation. Some
need more: the vSphereDB daemon listens on a socket in `/run/icinga-vspheredb`, which this image, like upstream's, does
not create.

### Custom PHP configuration

PHP reads extra `.ini` files from `/etc/php-8.5/conf.d/`, for the command line and for web requests. Create
`custom-php.ini`:

```ini
date.timezone = Europe/Berlin
```

Mount it in the `icingaweb2` service:

```yaml
    volumes:
      - icingaweb-data:/data
      - ./custom-php.ini:/etc/php-8.5/conf.d/zz-custom.ini:ro
```

Web requests keep `memory_limit` at `128M` and `max_execution_time` at `30`, as upstream's Apache does, because
`/etc/php-8.5/php-fpm.conf` sets them with `php_admin_value`. To change them, mount a complete replacement of that file.

### External authentication with X-Remote-User

As in the upstream image, the web server passes the `X-Remote-User` request header to Icinga Web 2 as `REMOTE_USER`.
With an external authentication backend, Icinga Web 2 signs in any client that sends the header, as the user it names,
without a password. Use it only behind a reverse proxy that authenticates users. Before you enable it:

- Remove the `ports:` mapping from the `icingaweb2` service and publish only the proxy. This closes the host port only.
  Every container that shares a network with `icingaweb2`, including `mariadb` in this example, can still connect to
  port 8080 directly.
- Treat everything that can reach port 8080 as inside the identity trust boundary, because it can send the header for
  any user. Where any of those peers is untrusted, use network controls, such as a firewall or a Kubernetes
  NetworkPolicy, that allow only the proxy to reach port 8080, and don't attach untrusted containers to the networks
  that `icingaweb2` joins.
- Configure the proxy to remove any `X-Remote-User` header that clients send and to set its own after it authenticates
  the user.

Then add the backend to the `icingaweb2` service:

```yaml
      icingaweb.authentication.autologin.backend: external
```

A user who authenticates at the proxy is signed in as that user. For example, with a proxy that accepts `icingaadmin`,
this request returns the dashboard instead of the login form:

```bash
curl -u icingaadmin:<proxy-password> https://<proxy-host>/dashboard
```

## Non-hardened images vs. Docker Hardened Images

### Migrate from icinga/icingaweb2

The entrypoint, its environment variables, port 8080, the application path `/`, the `/data` layout with its
`/etc/icingaweb2` and `/var/lib/icingaweb2` links, `icingacli`, and the module set are the same as upstream. These parts
differ:

- **User.** The image runs as UID 65532 instead of `www-data` (UID 33). A `/data` volume created by `icinga/icingaweb2`
  is owned by UID 33, and the entrypoint stops with `mkdir /data/etc/icingaweb2: permission denied`. Change the owner
  once before you switch images. Stop the container, then run this with your volume name:

  ```bash
  docker run --rm --user 0:0 --entrypoint chown -v icingaweb-data:/data dhi.io/icingaweb2:2 -R 65532:65532 /data
  ```

  Running the image as UID 33 does not work, because PHP-FPM and nginx can't write their runtime directories.

- **Web server.** nginx and PHP-FPM replace Apache and mod_php. Files mounted under `/etc/apache2` have no effect. The
  nginx configuration is `/etc/nginx/nginx.conf` and the PHP-FPM configuration is `/etc/php-8.5/php-fpm.conf`. To change
  either, mount a complete replacement file. If PHP-FPM or nginx exits, the container exits with status 1, so keep a
  restart policy.

- **PHP 8.5.** PHP 8.5 replaces PHP 8.2, and extra `.ini` files go in `/etc/php-8.5/conf.d/` instead of
  `/etc/php/8.2/apache2/conf.d/` and `/etc/php/8.2/cli/conf.d/`. Third-party modules must support PHP 8.5.

- **PHP extensions not included.** imagick, redis, igbinary, bcmath, bz2, calendar, dba, enchant, exif, FFI, ftp, imap,
  odbc, pdo_dblib, PDO_Firebird, PDO_ODBC, pspell, shmop, snmp, sysvmsg, sysvsem, sysvshm, tidy, and xmlrpc. Without
  imagick, Icinga Web 2 can't render inline pie charts as PNG images.

- **2.13 modules.** The `2.13` images ship the module releases that run on Icinga Web 2.13, as
  `icinga/icingaweb2:2.13.0` does. Their director module needs the incubator module, so list both, for example
  `icingaweb.enabledModules: director,incubator`. The `2.14` images have no incubator module.

- **Dev variants.** `-dev` images run as root and add a package manager, `apt` on Debian or `apk` on Alpine. The web
  server does not run as root and exits with
  `ERROR: the Icinga Web 2 web server does not run as root. Start the container with --user 65532:65532.` Pass
  `--user 65532:65532` to every container that uses your `/data` volume, including `icingacli` commands. As root, the
  entrypoint creates directories in `/data` that UID 65532 can't write.

  ```bash
  docker run -d --name icingaweb2 --user 65532:65532 -p 8080:8080 -v icingaweb-data:/data dhi.io/icingaweb2:2-dev
  ```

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
