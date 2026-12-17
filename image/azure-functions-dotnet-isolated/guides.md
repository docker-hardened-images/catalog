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

## Start an azure-functions-dotnet-isolated image

### Basic usage

This image ships the Azure Functions host and the .NET and ASP.NET Core runtimes for one .NET line. The tag names the
line: `4-dotnet-isolated10.0` runs apps that target `net10.0`, `4-dotnet-isolated11.0` apps that target `net11.0`. The
runtime is already in the image, so your Dockerfile copies only the published app. Versioned tags carry the version of
the host release on GitHub, for example `4.1056.200-dotnet-isolated10.0`; the versioned tags of
`mcr.microsoft.com/azure-functions/dotnet-isolated` carry Microsoft's own build numbers instead, which do not match.

The following app has two HTTP-triggered functions: `hello` needs no key, `secure` needs a function key.

`FuncApp.csproj`:

```xml
<Project Sdk="Azure.Functions.Sdk/1.1.0">
  <PropertyGroup>
    <TargetFramework>net10.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
  </PropertyGroup>
  <ItemGroup>
    <FrameworkReference Include="Microsoft.AspNetCore.App" />
    <PackageReference Include="Microsoft.Azure.Functions.Worker" Version="2.52.0" />
    <PackageReference Include="Microsoft.Azure.Functions.Worker.Extensions.Http" Version="3.3.0" />
    <PackageReference Include="Microsoft.Azure.Functions.Worker.Extensions.Http.AspNetCore" Version="2.1.1" />
  </ItemGroup>
  <ItemGroup>
    <None Update="host.json">
      <CopyToOutputDirectory>PreserveNewest</CopyToOutputDirectory>
    </None>
  </ItemGroup>
</Project>
```

`Program.cs`:

```csharp
using Microsoft.Azure.Functions.Worker.Builder;
using Microsoft.Extensions.Hosting;

var builder = FunctionsApplication.CreateBuilder(args);
builder.ConfigureFunctionsWebApplication();
builder.Build().Run();
```

`Functions.cs`:

```csharp
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Azure.Functions.Worker;

public class Functions
{
    [Function("hello")]
    public IActionResult Hello([HttpTrigger(AuthorizationLevel.Anonymous, "get")] HttpRequest req)
        => new OkObjectResult("hello from a .NET isolated function");

    [Function("secure")]
    public IActionResult Secure([HttpTrigger(AuthorizationLevel.Function, "get")] HttpRequest req)
        => new OkObjectResult("secure function reached");
}
```

`host.json`:

```json
{
  "version": "2.0"
}
```

`Dockerfile`, the one Azure Functions Core Tools generates for .NET 10 with both image references replaced and its two
App Service comment lines removed:

```dockerfile
FROM dhi.io/dotnet:10-sdk AS installer-env

COPY . /src/dotnet-function-app
RUN cd /src/dotnet-function-app && \
mkdir -p /home/site/wwwroot && \
dotnet publish *.csproj --output /home/site/wwwroot

FROM dhi.io/azure-functions-dotnet-isolated:4-dotnet-isolated10.0
ENV AzureWebJobsScriptRoot=/home/site/wwwroot \
    AzureFunctionsJobHost__Logging__Console__IsEnabled=true

COPY --from=installer-env ["/home/site/wwwroot", "/home/site/wwwroot"]
```

For `4-dotnet-isolated11.0`, set `TargetFramework` to `net11.0` in `FuncApp.csproj`, and in the `Dockerfile` use
`dhi.io/dotnet:11-sdk` and the `4-dotnet-isolated11.0` tag.

This image runs only on the `linux/amd64` platform. On Apple Silicon (M1, M2, M3), enable emulation and run
`export DOCKER_DEFAULT_PLATFORM=linux/amd64` before the commands in this guide, so that every `docker build` and
`docker run` uses `linux/amd64`.

Build the image and run it. Publish the port only on the loopback address because `hello` answers without
authentication. The examples use `curl` 7.71 or later to retry requests while the host starts. When the app is ready,
`hello` returns `hello from a .NET isolated function`.

```
docker build -t my-function-app .
docker run -d --name my-func -p 127.0.0.1:8080:80 my-function-app
curl -fs --retry 60 --retry-all-errors --retry-delay 1 --retry-max-time 60 --max-time 5 \
  http://127.0.0.1:8080/api/hello || docker logs my-func
docker rm -f my-func
```

The host listens on port 80 inside the container, as in `mcr.microsoft.com/azure-functions/dotnet-isolated`. Docker lets
the nonroot user bind port 80. Where your platform does not allow a nonroot process to bind a port below 1024, the host
exits with `Permission denied`; set `ASPNETCORE_URLS=http://+:8080` to move it to port 8080.

### Function keys

A function with `AuthorizationLevel.Function` needs a key. Outside Azure, store the keys in files: set
`AzureWebJobsSecretStorageType=files`. The host writes the key file of a function, `<function>.json`, to
`/usr/share/azure-functions-host/Secrets` on the first request to that function that carries a key, even a wrong one.

Wait for `/api/hello` to respond before sending the two requests to `/api/secure`.

```
docker run -d --name my-func-keys -p 127.0.0.1:8080:80 -e AzureWebJobsSecretStorageType=files my-function-app
if curl -fs --retry 60 --retry-all-errors --retry-delay 1 --retry-max-time 60 --max-time 5 \
  -o /dev/null http://127.0.0.1:8080/api/hello; then
  curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/api/secure
  curl -sS -o /dev/null -w '%{http_code}\n' 'http://127.0.0.1:8080/api/secure?code=any' &&
    docker cp my-func-keys:/usr/share/azure-functions-host/Secrets/secure.json .
else
  echo "The function app did not become ready. Run 'docker logs my-func-keys' to investigate." >&2
fi
```

Both requests to `/api/secure` return `401`. Pass the `value` from `secure.json` as `?code=<key>` to get a `200`
response. Then remove the container with `docker rm -f my-func-keys`.

### Read-only root filesystem

To run on a read-only root filesystem, mount a tmpfs on `/tmp`. The example also moves the host to port 8080, as for a
platform that forbids low ports:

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

## Non-hardened images vs. Docker Hardened Images

Compared with `mcr.microsoft.com/azure-functions/dotnet-isolated`:

- The image runs as the nonroot user (uid 65532), not root, and the `-dev` variants run as root. `/home/site/wwwroot` is
  owned by root, so the nonroot user cannot change your function app.
- The image starts the host directly. Upstream starts it through the scripts in `/opt/startup`, which first import the
  CA certificates in `/var/ssl/root` and start an Azure telemetry script. The start scripts are not in the image, so
  these variables are not read by them: `CONTAINER_NAME`, `FUNCTIONS_LOGS_MOUNT_PATH`, `FUNCTIONS_WORKER_RUNTIME`,
  `FUNCTIONS_WORKER_RUNTIME_VERSION`, `HOME`, `HOST_VERSION`, `RUNTIME_VERSION_INVENTORY_PROBE_HOST_ROOT`,
  `WEBSITES_INCLUDE_CLOUD_CERTS`, `WEBSITE_HOME_STAMPNAME`, `WEBSITE_OWNER_NAME`, `WEBSITE_SITE_NAME`,
  `WEBSITE_SLOT_NAME`, `WEBSITE_STAMP_DEPLOYMENT_ID`. The host itself still reads `FUNCTIONS_WORKER_RUNTIME`, which the
  image sets.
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
FROM dhi.io/azure-functions-dotnet-isolated:4-dotnet-isolated10.0-dev AS certs
COPY my-root-ca.crt /usr/local/share/ca-certificates/
RUN update-ca-certificates

FROM dhi.io/azure-functions-dotnet-isolated:4-dotnet-isolated10.0
COPY --from=certs /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
```

### FIPS variants

In FIPS variants, TLS connections of the host and of your function code use the OpenSSL FIPS provider. Elliptic-curve
key exchange is limited to the P-256, P-384 and P-521 curves, and a TLS 1.2 connection also needs the Extended Master
Secret extension. For example, the host refuses a client that offers only the ChaCha20-Poly1305 cipher suite, only the
X25519 key exchange, or TLS 1.2 without Extended Master Secret, and your function code cannot connect to a server that
accepts only the X25519 key exchange or TLS 1.2 without Extended Master Secret.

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
