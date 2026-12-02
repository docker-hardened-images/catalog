## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this rocker-tidyverse image

This Docker Hardened rocker-tidyverse image includes:

- `rserver` — RStudio Server, the browser-based R IDE, served on port 8787.
- `R` — the R interpreter and interactive console.
- `Rscript` — front end for running R scripts and one-liners non-interactively.
- `quarto` — the Quarto CLI bundled with RStudio Server, for rendering `.qmd` documents.
- `pandoc` — the document converter that R Markdown and Quarto use, available at `/usr/bin/pandoc`.
- `git` — version control for the RStudio Git pane and the `gert` package.
- `r`, `install2.r`, and `installGithub.r` — littler and its package-install helpers.
- The tidyverse and the rest of the upstream package set, including devtools, rmarkdown, arrow, and the RSQLite,
  RPostgres, RMariaDB, and duckdb database drivers.

For RStudio Server configuration and administration, see the
[RStudio Server documentation](https://docs.posit.co/ide/server-pro/). For the upstream image, see the
[Rocker Project](https://rocker-project.org/) and its
[rocker-versioned2 repository](https://github.com/rocker-org/rocker-versioned2).

## Start a rocker-tidyverse image

### Basic usage

Start RStudio Server with a password of your choice:

```console
$ docker run -d --name rstudio -p 8787:8787 -e PASSWORD=yourpassword dhi.io/rocker-tidyverse:<tag>
```

Open `http://localhost:8787` in a browser and sign in with the user name `rstudio` and the password you set.

If you start the container without `PASSWORD`, it generates a random password and prints it to the container logs:

```console
$ docker run -d --name rstudio -p 8787:8787 dhi.io/rocker-tidyverse:<tag>
$ docker logs rstudio
The password is set to <password>
If you want to set your own password, set the PASSWORD environment variable.
```

### Environment variables

| Variable       | Description                                                                            | Default                     | Required |
| -------------- | -------------------------------------------------------------------------------------- | --------------------------- | -------- |
| `PASSWORD`     | Password for the `rstudio` user. It is not passed into R sessions.                     | Random, printed to the logs | No       |
| `DISABLE_AUTH` | Set to `true` to turn off sign-in. Use this only on a trusted machine.                 | Unset (sign-in required)    | No       |
| `UMASK`        | File-creation mask applied to R sessions, for example `0002` for group-writable files. | `0022`                      | No       |
| `TZ`           | Time zone for R sessions.                                                              | `Etc/UTC`                   | No       |

Any other variable you set with `-e` is also available in R sessions through `Sys.getenv()`.

To skip the sign-in page for local, single-user work, disable authentication and publish the port on the loopback
interface only:

```console
$ docker run -d --name rstudio -p 127.0.0.1:8787:8787 -e DISABLE_AUTH=true dhi.io/rocker-tidyverse:<tag>
```

## Common rocker-tidyverse use cases

### Keep your work between containers

Projects, RStudio settings, and session history live in `/home/rstudio`. Mount a volume there to keep them when you
replace the container:

```console
$ docker run -d --name rstudio -p 8787:8787 -e PASSWORD=yourpassword \
  -v rstudio-home:/home/rstudio dhi.io/rocker-tidyverse:<tag>
```

R sessions run as the `rstudio` user, UID 1000 and GID 1000, the same UID as the upstream image's `rstudio` user. If you
bind-mount a host directory instead of a named volume, make sure UID 1000 can write to it. Packages you install go into
`/usr/local/lib/R/site-library`; mount a second volume there to keep them as well.

### Run R code without RStudio Server

The image has no entry point, so any command you pass replaces RStudio Server:

```console
$ docker run --rm dhi.io/rocker-tidyverse:<tag> Rscript -e 'library(dplyr, warn.conflicts = FALSE); mtcars |> count(cyl)'
  cyl  n
1   4 11
2   6  7
3   8 14
```

To render an R Markdown document from the current directory, mount it and run the container with your host UID so the
output file is writable:

```console
$ docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work dhi.io/rocker-tidyverse:<tag> \
  Rscript -e 'rmarkdown::render("report.Rmd")'
```

### Install additional R packages

Packages without compiled code install directly in the runtime image, from the RStudio console or with `Rscript`:

```console
$ docker run --rm dhi.io/rocker-tidyverse:<tag> Rscript -e 'install.packages("fortunes")'
```

The runtime image has no compiler, so packages with C, C++, or Fortran sources fail to install there with
`make: not found`. Use the `dev` variant for those. It includes `gcc`, `g++`, `gfortran`, `make`, `pkgconf`, the
development headers for the system libraries that the shipped packages use, and `apt-get` for anything else. To build an
image with extra packages, install them in a `dev` stage and copy the site library into the runtime stage:

```dockerfile
FROM dhi.io/rocker-tidyverse:<tag>-dev AS build
RUN Rscript -e 'install.packages("bitops", lib = "/usr/local/lib/R/site-library")'

FROM dhi.io/rocker-tidyverse:<tag>
COPY --from=build /usr/local/lib/R/site-library /usr/local/lib/R/site-library
```

A package copied this way only works in the runtime image if every system library it links is already there. If a
package needs a library you installed with `apt-get`, run RStudio Server from the `dev` variant instead. The `dev`
variant runs as root, but RStudio Server still starts R sessions as the `rstudio` user:

```console
$ docker run -d --name rstudio -p 8787:8787 -e PASSWORD=yourpassword dhi.io/rocker-tidyverse:<tag>-dev
```

## Non-hardened images vs. Docker Hardened Images

- **RStudio Server runs without root.** The upstream image starts as root and uses s6-overlay to set up the user before
  it launches RStudio Server. Here `/init` starts RStudio Server in the foreground as the container user, for the single
  `rstudio` account. Because of that, the upstream variables that need root at startup are not supported: `USERID` and
  `GROUPID` (remap the user's UID and GID), `USER` (rename the user), `ROOT` (grant `sudo`), and `RUNROOTLESS`. The UID
  is already 1000, so volumes owned by upstream's default user keep working. For other ownership, change the host
  directory's owner to UID 1000. Running with `--user` set to a UID that has no account in the image fails at startup
  with `rstudio-init: uid <uid> has no passwd entry; RStudio Server cannot start sessions for it`.
- **No `sudo` and no compiler in the runtime image.** The runtime image includes `bash` for the RStudio terminal and
  `git` for the Git pane, but not `sudo`, `python3`, `wget`, `pwgen`, or `xz`, and it cannot compile packages. Install
  system packages and compiled R packages with the `dev` variant, as shown in
  [Install additional R packages](#install-additional-r-packages).
- **R is installed in `/usr/lib/R`.** Upstream installs R in `/usr/local/lib/R` and sets `R_HOME` to that path. This
  image does not set `R_HOME` in the container environment, and R reports `/usr/lib/R` inside R sessions. In a
  Dockerfile, ask R for the path, for example `Rscript -e 'cat(R.home("etc"))'`, instead of hard-coding
  `/usr/local/lib/R`. `R`, `Rscript`, `r`, `install2.r`, `installGithub.r`, `rserver`, `rstudio-server`, and `quarto`
  are still available in `/usr/local/bin`, and user-installed packages still go into `/usr/local/lib/R/site-library`.
- **`pandoc` is the copy bundled with Quarto.** Upstream installs a separate, newer pandoc release. `/usr/bin/pandoc`
  here points to the pandoc that ships with RStudio Server's Quarto.
- **GitHub Copilot is not available in RStudio**, because its components are not included.
- **arrow has no cloud filesystems.** arrow is built without S3, Google Cloud Storage, or Azure support, so read cloud
  data with another client and pass local files or streams to arrow.
- **Debian only, and no FIPS variant.** RStudio Server has no musl build, so there is no Alpine variant. There is no
  FIPS variant because components such as Quarto's bundled tools, duckdb, and gert's libgit2 do their cryptography
  outside any FIPS 140 validated module.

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
