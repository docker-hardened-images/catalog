## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/imagemagick:<tag>`
- Mirrored image: `<your-namespace>/dhi-imagemagick:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this ImageMagick image

This Docker Hardened ImageMagick image includes:

- `magick` — the ImageMagick command-line tool and the image's entrypoint. The legacy command names `convert`,
  `identify`, `mogrify`, `composite`, `compare`, `montage` and `stream` are installed alongside it.
- `gs` — Ghostscript, which `magick` runs to read PDF, PostScript, EPS and AI files. FIPS variants don't include it.

Built-in formats include PNG, JPEG, WebP, TIFF, GIF, HEIC, AVIF and JPEG XL, plus PDF output. The DejaVu fonts and the
PostScript base fonts (`Helvetica`, `Times-Roman`, `Courier`, ...) are installed; `magick -list font` lists them.

## Start an ImageMagick image

The entrypoint is `magick` and there is no default command, so the arguments you pass go straight to `magick`. The
working directory is `/imgs`, and runtime and FIPS variants run as the nonroot user (uid 65532). Debian tags include
`7`, `7.1` and `7.1.2-38`; Alpine tags carry the distribution, such as `7.1-alpine3.24` (there is no bare `7` Alpine
tag).

```bash
$ docker run --rm dhi.io/imagemagick:<tag> -version
```

Mount the current directory at `/imgs` to work on host files. The first command writes ImageMagick's built-in logo to
`in.png` (skip it if you have an image of your own), and the second converts it to JPEG:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> logo: in.png
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> in.png out.jpg
```

`--user "$(id -u):$(id -g)"` runs `magick` with your uid, so it can write to a directory you own and the files it
creates belong to you. Without it, uid 65532 can't write to a typical `0755` host directory, and the conversion fails
with `magick: unable to open image 'out.jpg': No such file or directory`.

Under `--user`, commands that render text or read PDF files may also print
`Fontconfig error: No writable cache directories` because that uid has no home directory in the image. The output is not
affected; add `-e XDG_CACHE_HOME=/tmp` to give fontconfig a writable cache, as the examples below do.

To convert without a bind mount, stream the image through standard input and output:

```bash
$ docker run --rm -i dhi.io/imagemagick:<tag> - -resize 50% webp:- < in.png > half.webp
```

## Common ImageMagick use cases

### Inspect images

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> identify in.png out.jpg
in.png PNG 640x480 640x480+0+0 8-bit sRGB 256c 27434B 0.000u 0:00.000
out.jpg JPEG 640x480 640x480+0+0 8-bit sRGB 60304B 0.000u 0:00.000
```

`-format` prints only the properties you ask for:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> identify -format '%f %wx%h %m\n' in.png out.jpg
in.png 640x480 PNG
out.jpg 640x480 JPEG
```

### Create thumbnails in bulk

`mogrify` edits files in place; `-path` writes the results to another directory instead. Quote wildcards so ImageMagick
expands them inside the container:

```bash
$ mkdir -p thumbs
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> mogrify -path thumbs -resize 200x200 -format webp '*.png' '*.jpg'
```

This writes `thumbs/in.webp` and `thumbs/out.webp`, each 200x150.

### Use the legacy command names

Call a legacy command as a `magick` subcommand, or make it the entrypoint:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> mogrify -resize 50% thumbs/in.webp
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" --entrypoint identify dhi.io/imagemagick:<tag> thumbs/in.webp
```

Each command is also available at `/usr/local/bin/<name>`, for scripts that call `/usr/local/bin/magick` or
`/usr/local/bin/convert`. As in any ImageMagick 7 installation, `convert` prints a warning that it is deprecated in
favor of `magick`. `display`, `animate` and `import` need X11, which the image does not include.

### Convert HEIC, AVIF and JPEG XL images

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> photo.heic -quality 85 photo.jpg
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> in.png -quality 60 in.avif
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" dhi.io/imagemagick:<tag> in.png -quality 90 in.jxl
```

### Rasterize PDF pages

Ordinary variants read PDF, PostScript, EPS and AI files through Ghostscript. Set `-density` before the input to choose
the resolution:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -e XDG_CACHE_HOME=/tmp -v "$PWD:/imgs" dhi.io/imagemagick:<tag> -density 150 document.pdf page.png
$ docker run --rm --user "$(id -u):$(id -g)" -e XDG_CACHE_HOME=/tmp -v "$PWD:/imgs" dhi.io/imagemagick:<tag> -density 150 'document.pdf[0]' cover.png
```

The first command writes one file per page, `page-0.png`, `page-1.png` and so on; the second converts the first page
only. The image's security policy makes ImageMagick take file names literally, so `page-%d.png` is written as
`page-%d-0.png`, `page-%d-1.png` instead of being numbered through `%d`.

### Annotate an image

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -e XDG_CACHE_HOME=/tmp -v "$PWD:/imgs" dhi.io/imagemagick:<tag> in.png -font Helvetica -pointsize 36 -fill navy -gravity south -annotate +0+10 'Sample' labeled.png
```

## Security policy

The image ships ImageMagick's `limited` security policy with two changes: PDF, PostScript, EPS and AI files can be read,
and ImageMagick's own configuration directory, `/etc/ImageMagick-7`, can be read. Under this policy:

- SVG, MVG, MSL and plain-text (`TXT`) files can't be read. Reading `logo.svg`, for example, fails with
  `` attempt to perform an operation not authorized by the security policy `SVG' ``.
- URLs are not fetched (`https://...` inputs fail as missing files), and `@file` arguments, `|command` pipes and `fd:`
  inputs are refused. Download remote images first and pass the local file.
- Paths under `/etc`, `/proc` and `/sys` are refused. The one exception is `/etc/ImageMagick-7`, which is read-only:
  ImageMagick reads its configuration there, but writing a file into it is refused.
- File names are taken literally (see [Rasterize PDF pages](#rasterize-pdf-pages)).
- Resource limits apply: memory 768MiB, map 2GiB, disk 2GiB, area 32MP, width and height 16000 pixels, 4 threads, 240
  seconds per command and 64 images per list. `-limit` can lower these limits but not raise them.

Print the policy and the limits in force:

```bash
$ docker run --rm dhi.io/imagemagick:<tag> -list policy
$ docker run --rm dhi.io/imagemagick:<tag> -list resource
```

To use a different policy, mount your own `policy.xml` at `/usr/local/etc/ImageMagick-7/policy.xml`, the same path as in
`dpokidov/imagemagick` (in this image it leads to `/etc/ImageMagick-7/policy.xml`). The mounted file replaces the
shipped policy; it is not merged with it. This example allows only GIF, JPEG, PNG and WebP and tightens the limits:

```xml
<policymap>
  <policy domain="resource" name="memory" value="256MiB"/>
  <policy domain="resource" name="disk" value="1GiB"/>
  <policy domain="resource" name="width" value="8KP"/>
  <policy domain="resource" name="height" value="8KP"/>
  <policy domain="resource" name="area" value="16MP"/>
  <policy domain="resource" name="time" value="60"/>
  <policy domain="path" rights="none" pattern="@*"/>
  <policy domain="module" rights="none" pattern="*"/>
  <policy domain="module" rights="read|write" pattern="{GIF,JPEG,PNG,WEBP}"/>
</policymap>
```

```bash
$ docker run --rm -v "$PWD/policy.xml:/usr/local/etc/ImageMagick-7/policy.xml:ro" dhi.io/imagemagick:<tag> -list policy
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" -v "$PWD/policy.xml:/usr/local/etc/ImageMagick-7/policy.xml:ro" dhi.io/imagemagick:<tag> in.png -resize 50% small.webp
```

`-list policy` now prints the rules above, the WebP conversion succeeds, and reading any other format, for example
`in.tiff`, fails with `` attempt to perform an operation not authorized by the security policy `TIFF' ``. See
https://imagemagick.org/script/security-policy.php for the policy syntax.

## Build against MagickWand with a dev variant

Dev variants run as root and include a shell, the package manager, the ImageMagick headers, `MagickWand-config`,
`MagickCore-config` and pkg-config files. They don't include a compiler. This `thumbnail.c` reads an image and writes a
128x128 thumbnail:

```c
#include <stdio.h>
#include <MagickWand/MagickWand.h>

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: %s input output\n", argv[0]);
    return 2;
  }
  MagickWandGenesis();
  MagickWand *wand = NewMagickWand();
  if (MagickReadImage(wand, argv[1]) == MagickFalse ||
      MagickThumbnailImage(wand, 128, 128) == MagickFalse ||
      MagickWriteImage(wand, argv[2]) == MagickFalse) {
    ExceptionType severity;
    char *description = MagickGetException(wand, &severity);
    fprintf(stderr, "%s\n", description);
    return 1;
  }
  wand = DestroyMagickWand(wand);
  MagickWandTerminus();
  return 0;
}
```

Compile it in the dev variant and copy the binary into the runtime variant, which already has the ImageMagick libraries:

```dockerfile
FROM dhi.io/imagemagick:7-dev AS build
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev
WORKDIR /src
COPY thumbnail.c .
RUN gcc -O2 -o thumbnail thumbnail.c $(pkg-config --cflags --libs MagickWand)

FROM dhi.io/imagemagick:7
COPY --from=build /src/thumbnail /usr/local/bin/thumbnail
ENTRYPOINT ["thumbnail"]
```

```bash
$ docker build -t imagemagick-thumbnail .
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/imgs" imagemagick-thumbnail in.png thumb.webp
```

On Alpine, use `7.1-alpine3.24-dev` and `7.1-alpine3.24` and install the compiler with
`apk add --no-cache gcc musl-dev`. See https://imagemagick.org/script/magick-wand.php for the MagickWand API.

## FIPS variants

FIPS tags require a
[Docker Hardened Images Select or Enterprise subscription with FIPS access](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant).
[Mirror the repository](https://docs.docker.com/dhi/how-to/mirror/) into your organization's Docker Hub namespace and
wait for the FIPS tag to appear. Run `docker login` with credentials that can pull from the mirror, then replace
`YOUR_NAMESPACE` in both commands with your mirror's namespace.

FIPS variants configure the operating system's OpenSSL FIPS provider, which is active for anything in the image that
uses OpenSSL:

```bash
$ docker run --rm --entrypoint openssl YOUR_NAMESPACE/dhi-imagemagick:7-fips list -providers
```

ImageMagick itself does not use OpenSSL. Its two security features that depend on its own, non-validated cryptography
are compiled out: passphrase enciphering (`Cipher`) and the distributed pixel cache (`DPC`), which authenticates with a
shared secret. The `Features` line of `docker run --rm YOUR_NAMESPACE/dhi-imagemagick:7-fips -version` therefore lists
neither. ImageMagick still computes SHA-256 image signatures for non-security uses, such as `-format '%#'`. FIPS
variants differ from the ordinary variants as follows:

- `-encipher` and `-decipher` fail with `CipherSupportNotEnabled`. Images enciphered with an ordinary variant can't be
  deciphered with a FIPS variant.
- The distributed pixel cache is not available: `-distribute-cache` fails with `delegate library support not built-in`.
- Ghostscript is not included, so reading PDF, PostScript, EPS and AI files fails with
  `FailedToExecuteCommand 'gs' ...`. Writing PDF works.

## Non-hardened images vs. Docker Hardened Images

Compared with `docker.io/dpokidov/imagemagick:latest-trixie`, which this image replaces:

- The image runs as uid 65532 instead of root. Bind-mounted host directories need `--user`, as shown in
  [Start an ImageMagick image](#start-an-imagemagick-image).
- The image enforces the `limited` security policy described in [Security policy](#security-policy) instead of the
  `open` policy. Workflows that read SVG or text files, use `@file` arguments or number output files with `%d` need a
  custom policy.
- URL inputs can't be fetched, even with a custom policy: ImageMagick downloads URLs with `curl`, which the image does
  not include. Download remote images first and pass the local file, as described in
  [Security policy](#security-policy).
- `display`, `animate` and `import` are not available.
- Runtime variants have no bash and no package manager. The format libraries' own tools, such as `cwebp`, `cjxl` and
  `heif-enc`, are not included, and neither are Ghostscript's `ps2pdf`-style scripts on Debian; use `magick` for these
  conversions.
- Alpine variants can't read or write JBIG.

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
