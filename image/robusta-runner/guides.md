## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/robusta-runner:<tag>`
- Mirrored image: `<your-namespace>/dhi-robusta-runner:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Robusta Runner receives Prometheus alerts and Kubernetes events, runs the playbooks that match them, and sends the
resulting findings to sinks. The image has no entrypoint; its command is `python3 -u -m robusta.runner.main`, the same
as the upstream `robustadev/robusta-runner` image. The working directory is `/app`, and the runner listens on port 5000.
The runner reads its configuration from the file named by `PLAYBOOKS_CONFIG_FILE_PATH`. Robusta is documented at
<https://docs.robusta.dev/>.

Choose a tag by how you run the runner. Each tag also has an Alpine version, for example `0-alpine3.24-compat`.

| Tag                         | Use it for                                                                                                     |
| --------------------------- | -------------------------------------------------------------------------------------------------------------- |
| `0`, `0-fips`               | Standalone containers and derived images with preinstalled playbook packages                                   |
| `0-compat`, `0-compat-fips` | The upstream Robusta Helm chart, and installing playbook repositories at runtime (over SSH in `0-compat` only) |
| `0-dev`, `0-fips-dev`       | Building playbook packages and debugging                                                                       |

## Start a Robusta Runner image

This configuration adds a line of text to every `HighCPU` alert and writes the findings to a file:

```bash
$ cat > active_playbooks.yaml <<'EOF'
global_config: {}
playbook_repos: {}
sinks_config:
  - file_sink:
      name: findings
      file_name: /tmp/findings.json
active_playbooks:
  - triggers:
      - on_prometheus_alert:
          alert_name: HighCPU
    actions:
      - template_enricher:
          template: "Alert on pod ${pod}"
EOF
$ docker run -d --name robusta-runner -p 5000:5000 \
    -e PLAYBOOKS_CONFIG_FILE_PATH=/etc/robusta/config/active_playbooks.yaml \
    -v "$PWD/active_playbooks.yaml:/etc/robusta/config/active_playbooks.yaml:ro" \
    dhi.io/robusta-runner:<tag>
```

Outside Kubernetes, the runner logs errors about cluster discovery and keeps running. Once
<http://localhost:5000/healthz> returns `200`, send it an Alertmanager webhook:

```bash
$ cat > alert.json <<'EOF'
{
  "receiver": "robusta",
  "status": "firing",
  "externalURL": "",
  "groupKey": "{}:{}",
  "version": "4",
  "alerts": [
    {
      "status": "firing",
      "labels": {"alertname": "HighCPU", "severity": "warning", "pod": "web-1"},
      "annotations": {"summary": "CPU usage is high"},
      "startsAt": "2026-01-01T00:00:00Z",
      "endsAt": "0001-01-01T00:00:00Z",
      "generatorURL": "",
      "fingerprint": "0123456789abcdef"
    }
  ]
}
EOF
$ curl -X POST -H 'Content-Type: application/json' --data @alert.json http://localhost:5000/api/alerts
$ docker cp robusta-runner:/tmp/findings.json .
```

The runner replies `{"success":true}`, and `findings.json` contains `Alert on pod web-1`.

## Common Robusta Runner use cases

### Deploy with the Robusta Helm chart

Use a `-compat` tag with the upstream chart. The chart's `preStop` hook runs `bash`, which only the compat and dev tags
include. Pick the chart version that matches the image's Robusta version, for example chart `0.57.0` with
`0.57.0-compat`.

Create a pull secret for `dhi.io` in the namespace you install into, then set the runner image in an extra values file.
Leave `image.registry` unchanged: the chart uses it for its other images.

```bash
$ kubectl create secret docker-registry dhi-pull --docker-server=dhi.io \
    --docker-username=<username> --docker-password=<access-token>
$ cat > dhi-values.yaml <<'EOF'
runner:
  image: dhi.io/robusta-runner:<version>-compat
  imagePullSecrets:
    - name: dhi-pull
EOF
$ helm repo add robusta https://robusta-charts.storage.googleapis.com && helm repo update
$ helm install robusta robusta/robusta --version <version> \
    -f ./generated_values.yaml -f ./dhi-values.yaml --set clusterName=<cluster-name>
```

`generated_values.yaml` is the values file from Robusta's installation instructions.

#### Upgrade playbooks and Teams sinks to 0.57.0

Robusta 0.57.0 ignores the former `webhook_override` field in the Microsoft Teams sink. Configure one `ms_teams_sink`
per destination, set each sink's `webhook_url`, and use the sink's `scope` to route findings (for example by namespace).
See the
[Teams sink configuration](https://github.com/robusta-dev/robusta/blob/0.57.0/docs/configuration/sinks/ms-teams.rst).

Review custom playbooks and remove or replace uses of `trigger_workflow_event`, which was removed. The remaining
`trigger_workflow` action accepts Prometheus Kubernetes alerts; it is not a drop-in replacement for other events.

#### Read-only root filesystem

Don't set `runner.hardenedFs`. Its init container copies the virtual environment with `cp -a`, which fails as UID 65532
on the Debian-based tags, and the runner never writes to the image's virtual environment. Set a read-only root
filesystem directly and give the runner the directories it writes to. It always writes to `/tmp`. The other two volumes
are only for [installing playbook repositories at runtime](#install-playbook-repositories-at-runtime): the runner clones
git repositories into `/app/robusta-git` and installs packages into `/var/lib/robusta-runner/plugins`.

```yaml
runner:
  securityContext:
    container:
      readOnlyRootFilesystem: true
  extraVolumes:
    - name: runner-tmp
      emptyDir: {}
    - name: runner-git
      emptyDir: {}
    - name: runner-plugins
      emptyDir: {}
  extraVolumeMounts:
    - name: runner-tmp
      mountPath: /tmp
    - name: runner-git
      mountPath: /app/robusta-git
    - name: runner-plugins
      mountPath: /var/lib/robusta-runner/plugins
```

A volume at `/var/lib/robusta-runner/plugins` hides the packages that an image built as in
[Preinstall playbook packages](#preinstall-playbook-packages) ships there, and the runner exits with
`ModuleNotFoundError`. With only preinstalled packages, leave out `runner-git` and `runner-plugins`; the runner only
reads the preinstalled packages.

In `-compat` tags, if a playbook repository uses a `git@` URL with a `key`, also mount an `emptyDir` at
`/home/nonroot/.ssh`.

#### Persistent playbooks storage

With `playbooksPersistentVolume: true`, set the pod's `fsGroup` so that UID 65532 can write to the volume:

```yaml
playbooksPersistentVolume: true
runner:
  securityContext:
    pod:
      fsGroup: 65532
```

### Add custom actions

Custom actions ship as playbook packages: Python projects with a `pyproject.toml` whose `[tool.poetry]` name matches the
package directory. See Robusta's
[playbook repository documentation](https://docs.robusta.dev/master/playbook-reference/actions/develop-actions/playbook-repositories.html).

#### Install playbook repositories at runtime

The `-compat` and `-compat-fips` tags include `pip`. Playbook repositories from `playbookRepos` install into
`/var/lib/robusta-runner/plugins`, the only location the runner can install to. Both tags install from HTTPS git URLs,
optionally at a `branch` or tag, from HTTPS `.tgz` archives, and from `file://` paths:

```yaml
playbookRepos:
  my_playbooks:
    url: "https://github.com/<org>/<repository>.git"
    branch: "<tag>"
  my_other_playbooks:
    url: "https://<host>/my_other_playbooks-1.0.0.tgz"
```

Only `-compat` tags also install from `git@` URLs with a `key`; `-compat-fips` tags don't include OpenSSH.

Dependencies that the image already provides aren't reinstalled. A playbook package that requires a different version of
one of those packages can't replace it, and fails to install or to import.

#### Private git repositories

Don't put credentials in the git URL: the runner logs the URL whenever it clones a repository. Give git a credential
file instead. Write a line such as `https://<username>:<token>@github.com` to a file that only you can read, and create
a Secret from it, which keeps the token out of your shell history:

```bash
$ kubectl create secret generic playbooks-git \
    --from-file=credentials=./git-credentials
```

Add these entries to the runner values, merging the volume lists with the ones above:

```yaml
runner:
  additional_env_vars:
    - name: GIT_CONFIG_COUNT
      value: "1"
    - name: GIT_CONFIG_KEY_0
      value: credential.helper
    - name: GIT_CONFIG_VALUE_0
      value: store --file=/etc/robusta/git/credentials
  extraVolumes:
    - name: playbooks-git
      secret:
        secretName: playbooks-git
  extraVolumeMounts:
    - name: playbooks-git
      mountPath: /etc/robusta/git
      readOnly: true
```

This works in both `-compat` and `-compat-fips` tags. If authentication fails, the runner logs the failed `git clone`
with `Authentication failed` in git's output. git can also report `unable to get credential storage lock`, because it
can't update the read-only file. That message alone doesn't mean authentication failed.

#### Preinstall playbook packages

The runtime and FIPS runtime tags don't include `pip`. Build the package with the matching dev tag and copy it into
`/var/lib/robusta-runner/plugins`:

```dockerfile
FROM dhi.io/robusta-runner:<tag>-dev AS build
COPY my_playbooks /src/my_playbooks
RUN python -m pip install --no-cache-dir --no-build-isolation --prefix /out /src/my_playbooks

FROM dhi.io/robusta-runner:<tag>
COPY --from=build /out /var/lib/robusta-runner/plugins
```

```bash
$ docker build -t my-robusta-runner .
```

Use the same `<tag>` in both stages, for example `0-dev` and `0`, or `0-fips-dev` and `0-fips`. For the Helm chart, make
the final stage a compat tag, such as `0-compat` or `0-compat-fips`, so that the chart's `preStop` hook can run, and
don't mount a volume at `/var/lib/robusta-runner/plugins`. Instead of building an image, you can also mount the `/out`
tree read-only at `/var/lib/robusta-runner/plugins`.

Load the package by its import name, with `pip_install: false`. In the chart, put the same entry under `playbookRepos`:

```yaml
playbook_repos:
  my_playbooks:
    url: "file:///var/lib/robusta-runner/plugins"
    pip_install: false
```

To also install playbook repositories at runtime, the writable volume at `/var/lib/robusta-runner/plugins` must hold
every package. Copy the package source to another path in a compat image instead, and list it as a `file://` repository
without `pip_install: false`. The runner then installs it into the volume at startup, next to the other repositories:

```dockerfile
FROM dhi.io/robusta-runner:0-compat
COPY my_playbooks /opt/my_playbooks
```

```yaml
playbookRepos:
  my_playbooks:
    url: "file:///opt/my_playbooks"
```

### Use a FIPS variant

In FIPS variants, Python's `ssl` and `hashlib` modules, `cryptography`, git over HTTPS, and, in the compat and dev tags,
`curl` and `pip` use the FIPS-validated OpenSSL provider. `kubectl` uses the Go FIPS module, which restricts TLS to
approved algorithms. Code that uses an unapproved algorithm fails:

```bash
$ docker run --rm dhi.io/robusta-runner:<tag>-fips python3 -c "import hashlib; hashlib.md5(b'x')"
```

The command exits with `_hashlib.UnsupportedDigestmodError: [digital envelope routines] unsupported`.

The FIPS variants have these limitations:

- They don't include OpenSSH, because its key exchange calls OpenSSL functions outside the FIPS provider. Playbook
  repositories with `git@` URLs or a `key` don't work: git fails with `ssh: not found`, the repository isn't loaded, and
  the runner logs `Failed to add playbooks repo <name>`. The runner can keep running and answer `/healthz` without those
  playbooks, so check its logs for that line. Use HTTPS git URLs or `.tgz` archives instead, as in
  [Install playbook repositories at runtime](#install-playbook-repositories-at-runtime), with a credential file for
  [private git repositories](#private-git-repositories).
- Git computes object IDs (SHA-1 or SHA-256) with its own code, outside the FIPS provider.
- Robusta hashes playbook and action definitions with MD5 to identify them. These hashes aren't used for security and
  are served by OpenSSL's default provider, outside the FIPS boundary.
- Key generation through `cryptography` (for example `rsa.generate_private_key`) runs outside the FIPS provider and
  isn't refused for unapproved sizes or curves. The runner and its bundled integrations don't generate keys; they load
  existing ones. If your own playbook code needs a new key, generate it with `openssl genpkey`, which uses the FIPS
  provider, and load it.
- For `curl`, only HTTP and HTTPS are in scope.
- In `-fips-dev` tags, the package manager (`apt` or `apk`) is image maintenance tooling, outside the FIPS scope.
- FIPS variants don't include the pure-Python `rsa` package or its `pyrsa-*` commands, which don't use the FIPS
  provider. Robusta and `google-auth` use `cryptography` instead. Playbook code that imports `rsa` fails with
  `ModuleNotFoundError`. Playbook packages that depend on `google-auth` install without `rsa`.

### Use a dev variant

Dev tags run as root and include a shell, `apt` (Debian) or `apk` (Alpine), and `pip`, which installs into the runner's
virtual environment as in the upstream image. Use them as the build stage for playbook packages.

## Non-hardened images vs. Docker Hardened Images

- Runtime and compat tags run as UID 65532 instead of root. `SSH_ROOT_DIR` is `/home/nonroot/.ssh` (`/root/.ssh` in dev
  tags).
- `ENABLE_TELEMETRY` is `false`. With the upstream default, the runner sends usage data to Robusta, starts Sentry, and
  checks for updates at startup. Set `ENABLE_TELEMETRY=true` to restore that.
- Runtime tags don't include `bash` or `pip`, and the virtual environment is read-only in every non-dev tag. Install
  playbook packages as described in [Add custom actions](#add-custom-actions).
- The virtual environment is `/usr/lib/robusta-runner`, and `/venv` links to it.
- The home directory is `/home/nonroot` instead of `/root` (dev tags keep `/root`). In compat tags pip caches in
  `/home/nonroot/.cache/pip`, so mount a pip cache volume at `/home/nonroot/.cache` instead of `/root/.cache`.
- `/usr/local/bin/python3` is the system Python 3.11 interpreter, as in the upstream image, but `/usr/local/bin` has no
  `pip`. Use `python3 -m pip` in compat and dev tags.
- `PYTHONPATH` is `:.`, upstream's value without `/app/src`, which the image doesn't include. Modules in the working
  directory, `/app` by default, import as they do upstream. `ENV_TYPE` isn't set.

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
