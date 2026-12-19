## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

See the how-to
[work with containers and Azure Functions](https://learn.microsoft.com/en-us/azure/azure-functions/functions-how-to-custom-container)
for more information on how to deploy function apps on Azure using docker images.

## Start an azure-functions-powershell image

### Basic usage

This image ships the Azure Functions host, the PowerShell 7.6 language worker and the .NET runtime the worker runs on.
The tag names the PowerShell line: `4-powershell7.6`. Your Dockerfile copies only the function app. Versioned tags carry
the version of the host release on GitHub, for example `4.1056.200-powershell7.6`; the versioned tags of
`mcr.microsoft.com/azure-functions/powershell` carry Microsoft's own build numbers, which do not match.

The following app has two HTTP-triggered functions: `hello` needs no key, `secure` needs a function key.

`host.json`:

```json
{
  "version": "2.0",
  "managedDependency": {
    "enabled": true
  },
  "extensionBundle": {
    "id": "Microsoft.Azure.Functions.ExtensionBundle",
    "version": "[4.*, 5.0.0)"
  }
}
```

`profile.ps1`:

```powershell
# Azure Functions profile.ps1
#
# This profile.ps1 will get executed every "cold start" of your Function App.
# You can define helper functions, run commands, or specify environment variables here.
```

`requirements.psd1`:

```powershell
# This file enables modules to be automatically managed by the Functions service.
# See https://aka.ms/functionsmanageddependency for additional information.
#
@{
    # For latest supported version, go to 'https://www.powershellgallery.com/packages/Az'.
    # To use the Az module in your function app, please uncomment the line below.
    # 'Az' = 'MAJOR_VERSION.*'
}
```

`hello/function.json`:

```json
{
  "bindings": [
    {
      "authLevel": "anonymous",
      "type": "httpTrigger",
      "direction": "in",
      "name": "Request",
      "methods": ["get", "post"]
    },
    {
      "type": "http",
      "direction": "out",
      "name": "Response"
    }
  ]
}
```

`hello/run.ps1`:

```powershell
using namespace System.Net
param($Request, $TriggerMetadata)
Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
    StatusCode  = [HttpStatusCode]::OK
    ContentType = 'text/plain'
    Body        = "hello from PowerShell $($PSVersionTable.PSVersion)"
})
```

`secure/function.json`:

```json
{
  "bindings": [
    {
      "authLevel": "function",
      "type": "httpTrigger",
      "direction": "in",
      "name": "Request",
      "methods": ["get", "post"]
    },
    {
      "type": "http",
      "direction": "out",
      "name": "Response"
    }
  ]
}
```

`secure/run.ps1`:

```powershell
using namespace System.Net
param($Request, $TriggerMetadata)
Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
    StatusCode  = [HttpStatusCode]::OK
    ContentType = 'text/plain'
    Body        = "secure function reached"
})
```

`Dockerfile`, the one Azure Functions Core Tools generates for PowerShell, with the image reference replaced and its two
App Service comment lines removed:

```dockerfile
FROM dhi.io/azure-functions-powershell:4-powershell7.6
ENV AzureWebJobsScriptRoot=/home/site/wwwroot \
    AzureFunctionsJobHost__Logging__Console__IsEnabled=true

COPY . /home/site/wwwroot
```

The app must contain `profile.ps1` and `requirements.psd1`; Azure Functions Core Tools creates both. On the runtime
variants the host runs as the nonroot user and `/home/site/wwwroot` is owned by root, so the host cannot add a missing
one, and the log shows `Access to the path '/home/site/wwwroot/requirements.psd1' is denied.`

The image includes the Azure Functions extension bundle under `/FuncExtensionBundles`. An app whose `host.json` asks for
bundle version `[4.*, 5.0.0)` loads it from there and downloads nothing at start.

This image runs only on the `linux/amd64` platform. On Apple Silicon (M1, M2, M3), enable emulation and run
`export DOCKER_DEFAULT_PLATFORM=linux/amd64` before the commands in this guide, so that every `docker build` and
`docker run` uses `linux/amd64`.

Build the image and run it. Publish the port only on the loopback address because `hello` answers without
authentication. The examples use `curl` 7.71 or later to retry requests while the host starts. When the app is ready,
`hello` returns `hello from PowerShell 7.6.<patch>`.

```
docker build -t my-function-app .
docker run -d --name my-func -p 127.0.0.1:8080:80 my-function-app
curl -fs --retry 60 --retry-all-errors --retry-delay 1 --retry-max-time 60 --max-time 5 \
  http://127.0.0.1:8080/api/hello || docker logs my-func
docker rm -f my-func
```

The host listens on port 80 inside the container, as in `mcr.microsoft.com/azure-functions/powershell`. Docker lets the
nonroot user bind port 80. Where your platform does not allow a nonroot process to bind a port below 1024, the host
exits with `Permission denied`; set `ASPNETCORE_URLS=http://+:8080` to move it to port 8080.

### Function keys

A function whose `function.json` sets `"authLevel": "function"` needs a key. Outside Azure, store the keys in files: set
`AzureWebJobsSecretStorageType=files`. The host writes the key file of a function, `<function>.json`, to
`/usr/share/azure-functions-host/Secrets` on the first request to that function that carries a key, even a wrong one.

Wait for `/api/hello` to respond before sending the two requests to `/api/secure`.

```
docker run -d --name my-func-keys -p 127.0.0.1:8080:80 -e AzureWebJobsSecretStorageType=files my-function-app
if curl -fs --retry 60 --retry-all-errors --retry-delay 1 --retry-max-time 60 --max-time 5 \
  -o /dev/null http://127.0.0.1:8080/api/hello; then
  curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/api/secure
  curl -sS -o /dev/null -w '%{http_code}\n' 'http://127.0.0.1:8080/api/secure?code=any' &&
    keys=$(mktemp -d) &&
    docker cp my-func-keys:/usr/share/azure-functions-host/Secrets/secure.json "$keys/"
else
  echo "The function app did not become ready. Run 'docker logs my-func-keys' to investigate." >&2
fi
```

Both requests to `/api/secure` return `401`. The key file is copied to a private temporary directory, outside the build
context, so a later `docker build` does not copy it into the image. Pass the `value` from `"$keys/secure.json"` as
`?code=<key>` to get a `200` response. Then remove the container and the copy with `docker rm -f my-func-keys` and
`rm -r "$keys"`.

### Read-only root filesystem

The runtime variants can run on a read-only root filesystem with a tmpfs on `/tmp`. The example also moves the host to
port 8080, as for a platform that forbids low ports:

```
docker run -d --name my-func-ro --read-only --tmpfs /tmp -p 127.0.0.1:8080:8080 \
  -e ASPNETCORE_URLS=http://+:8080 my-function-app
docker rm -f my-func-ro
```

With file-stored keys, also mount a named volume on the key directory:

```
docker run -d --name my-func-ro-keys --read-only --tmpfs /tmp \
  -v my-func-keys:/usr/share/azure-functions-host/Secrets -p 127.0.0.1:8080:8080 \
  -e ASPNETCORE_URLS=http://+:8080 -e AzureWebJobsSecretStorageType=files my-function-app
```

The `my-func-keys` volume keeps the function keys after the container is removed. When you no longer need them, run
`docker rm -f my-func-ro-keys` and then `docker volume rm my-func-keys`.

An app that lists modules in `requirements.psd1` (managed dependencies) also needs a writable mount at
`/home/nonroot/.local/share/AzureFunctions`, where the worker stores the modules it downloads from the PowerShell
Gallery, for example `--tmpfs /home/nonroot/.local/share/AzureFunctions:uid=65532,gid=65532`.

## Non-hardened images vs. Docker Hardened Images

Compared with `mcr.microsoft.com/azure-functions/powershell`:

- The image runs as the nonroot user (uid 65532), not root, and the `-dev` variants run as root. `/home/site/wwwroot` is
  owned by root, so the nonroot user cannot change your function app, and the app must already contain `profile.ps1` and
  `requirements.psd1`.
- The image starts the host directly. Upstream starts it through the scripts in `/opt/startup`, which first import the
  CA certificates in `/var/ssl/root` and start an Azure telemetry script. The start scripts are not in the image, so
  these variables are not read by them: `CONTAINER_NAME`, `FUNCTIONS_LOGS_MOUNT_PATH`, `FUNCTIONS_WORKER_RUNTIME`,
  `FUNCTIONS_WORKER_RUNTIME_VERSION`, `HOME`, `HOST_VERSION`, `RUNTIME_VERSION_INVENTORY_PROBE_HOST_ROOT`,
  `WEBSITES_INCLUDE_CLOUD_CERTS`, `WEBSITE_HOME_STAMPNAME`, `WEBSITE_OWNER_NAME`, `WEBSITE_SITE_NAME`,
  `WEBSITE_SLOT_NAME`, `WEBSITE_STAMP_DEPLOYMENT_ID`. The host itself still reads `FUNCTIONS_WORKER_RUNTIME` and
  `FUNCTIONS_WORKER_RUNTIME_VERSION`, which the image sets.
- The image does not set `HOME`: it is `/home/nonroot`, and `/root` in the `-dev` variants; upstream sets it to `/home`.
  The paths `/home/nonroot/site` and `/root/site` link to `/home/site`.
- The key directory is `/usr/share/azure-functions-host/Secrets`, owned by the nonroot user with mode `0750`; upstream's
  is mode `0777`.
- The image does not include `curl`, and the runtime variants include no shell or package manager.
- The image trusts only the root CAs of the Debian `ca-certificates` package. Upstream also trusts the root CAs in
  `/usr/local/share/ca-certificates`, some of which the Debian list does not hold, so a call from your function to a
  server whose certificate chains to one of those roots fails in this image.

To trust another root CA, add its PEM file in a stage that uses the matching `-dev` tag (`-fips-dev` for a FIPS tag),
and copy the CA bundle into the final stage:

```dockerfile
FROM dhi.io/azure-functions-powershell:4-powershell7.6-dev AS certs
COPY my-root-ca.crt /usr/local/share/ca-certificates/
RUN update-ca-certificates

FROM dhi.io/azure-functions-powershell:4-powershell7.6
COPY --from=certs /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
```

### FIPS variants

In FIPS variants, the .NET cryptography classes and the TLS connections of the host and of your function code use the
OpenSSL FIPS provider. An algorithm the provider does not approve fails: for example, encrypting with `TripleDES` in a
function throws an error. Elliptic-curve key exchange is limited to the P-256, P-384 and P-521 curves, and a TLS 1.2
connection also needs the Extended Master Secret extension. For example, the host refuses a client that offers only the
ChaCha20-Poly1305 cipher suite, only the X25519 key exchange, or TLS 1.2 without Extended Master Secret, and
`Invoke-WebRequest` in your function cannot connect to a server that accepts only the X25519 key exchange or TLS 1.2
without Extended Master Secret.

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
