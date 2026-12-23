## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a jmeter image

This image runs [Apache JMeter](https://jmeter.apache.org) 5.6.3 on the Eclipse Temurin 21 JRE. The container takes the
same arguments as the `jmeter` command. Pass `-n` to run a test plan in non-GUI mode, because the container has no
display for the JMeter GUI. `docker run --rm dhi.io/jmeter:<tag> '-?'` lists the options. JMeter 5.6.3 prints two Log4j
warnings on stderr at every start, about plugin package scanning and the GUI log appender; they don't affect the run.
Tags without a distro suffix, such as `5` or `5.6.3`, are Debian 13; Alpine 3.24 tags contain `alpine`, such as
`5-alpine`.

### Basic usage

Test plans are `.jmx` files, usually built in the JMeter GUI. In an empty directory, save this plan as `plan.jmx`. Two
threads each send five HTTPS GET requests to the host that the `host` property names:

```bash
$ cat > plan.jmx <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<jmeterTestPlan version="1.2" properties="5.0" jmeter="5.6.3">
  <hashTree>
    <TestPlan guiclass="TestPlanGui" testclass="TestPlan" testname="Test Plan">
      <elementProp name="TestPlan.user_defined_variables" elementType="Arguments">
        <collectionProp name="Arguments.arguments"/>
      </elementProp>
    </TestPlan>
    <hashTree>
      <ThreadGroup guiclass="ThreadGroupGui" testclass="ThreadGroup" testname="Users">
        <stringProp name="ThreadGroup.num_threads">${__P(threads,2)}</stringProp>
        <stringProp name="ThreadGroup.ramp_time">1</stringProp>
        <stringProp name="ThreadGroup.on_sample_error">continue</stringProp>
        <elementProp name="ThreadGroup.main_controller" elementType="LoopController"
            guiclass="LoopControlPanel" testclass="LoopController">
          <boolProp name="LoopController.continue_forever">false</boolProp>
          <stringProp name="LoopController.loops">${__P(loops,5)}</stringProp>
        </elementProp>
      </ThreadGroup>
      <hashTree>
        <HTTPSamplerProxy guiclass="HttpTestSampleGui" testclass="HTTPSamplerProxy" testname="GET /">
          <elementProp name="HTTPsampler.Arguments" elementType="Arguments">
            <collectionProp name="Arguments.arguments"/>
          </elementProp>
          <stringProp name="HTTPSampler.protocol">${__P(protocol,https)}</stringProp>
          <stringProp name="HTTPSampler.domain">${__P(host)}</stringProp>
          <stringProp name="HTTPSampler.port">${__P(port,)}</stringProp>
          <stringProp name="HTTPSampler.path">/</stringProp>
          <stringProp name="HTTPSampler.method">GET</stringProp>
        </HTTPSamplerProxy>
        <hashTree/>
      </hashTree>
    </hashTree>
  </hashTree>
</jmeterTestPlan>
EOF
```

Mount the directory at `/tests` and run the plan, with `<target-host>` set to the host name of the server to test:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/tests" dhi.io/jmeter:<tag> \
  -n -t /tests/plan.jmx -Jhost=<target-host> -l /tests/results.jtl -j /tests/jmeter.log
```

JMeter ends the run with a `summary =` line that counts 10 samples and their errors, and leaves the results in
`results.jtl` and its log in `jmeter.log`.

- The image runs as UID 65532, and on Linux a host directory is usually writable only by its owner.
  `--user "$(id -u):$(id -g)"` runs JMeter with your user ID, so it can write to the mounted directory.
- The working directory, `/opt/apache-jmeter-5.6.3`, is read-only for the container's user. Give `-t`, `-l`, `-j` and
  `-o` absolute paths in a mounted directory. Without `-j`, the log goes to `/tmp/jmeter.log` in the container.
- With `--read-only`, add `--tmpfs /tmp` for the default log and the report generator's temporary files. FIPS tags need
  `--tmpfs /tmp:exec`: BouncyCastle FIPS loads native libraries it unpacks there.
- The image sets `TZ=Europe/Amsterdam`, as `justb4/jmeter` does, for the dates JMeter prints and logs. Pass
  `-e TZ=<zone>` to change it.

## Common jmeter use cases

### Pass properties to the test plan

`-J<name>=<value>` sets a JMeter property, which a plan reads with the `__P` function. The example plan reads `threads`
(default 2), `loops` (default 5), `protocol` (default `https`), `host`, and `port` (the protocol's default port when not
set). This run sends 40 plain HTTP requests to port 8080:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/tests" dhi.io/jmeter:<tag> \
  -n -t /tests/plan.jmx -Jhost=<target-host> -Jprotocol=http -Jport=8080 -Jthreads=4 -Jloops=10
```

### Generate the HTML report

Add `-e -o` to build JMeter's HTML dashboard when the test ends:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/tests" dhi.io/jmeter:<tag> \
  -n -t /tests/plan.jmx -Jhost=<target-host> -l /tests/results.jtl -j /tests/jmeter.log \
  -e -o /tests/report -f
```

Then open `report/index.html` in a browser. `-f` deletes the results file and the report folder of an earlier run, which
JMeter otherwise refuses to reuse for a report. The report generator keeps its temporary files in `/tmp/jmeter-report`
in the container. To build a dashboard from an existing results file instead, run with `-g /tests/results.jtl` and `-o`
pointing to a new folder, without `-n`.

### Load plugins

Mount a directory of plugin jars at `/plugins`. The entrypoint passes `-Jsearch_paths=/plugins` and
`-Juser.classpath=/plugins`, so JMeter loads the jars from there, next to the plugins in `lib/ext`:

```bash
$ mkdir -p plugins
$ cp <path-to-plugin>.jar plugins/
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/tests" -v "$PWD/plugins:/plugins:ro" \
  dhi.io/jmeter:<tag> -n -t /tests/plan.jmx -Jhost=<target-host> -j /tests/jmeter.log
```

`jmeter.log` then shows `Adding to classpath and loader: /plugins`. Without the mount, it warns `Can't read /plugins`,
which is harmless. To load plugins from another path, pass `-Jsearch_paths=<path> -Juser.classpath=<path>`, which
replace the `/plugins` values.

### Set the JVM heap size

On runtime and FIPS tags, the heap is 80% of the container's memory limit, or of the host's memory when the container
has no limit. Size it through the limit, and read the result, in bytes, from the `Max memory` line of `jmeter.log`:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/tests" --memory 2g dhi.io/jmeter:<tag> \
  -n -t /tests/plan.jmx -Jhost=<target-host> -j /tests/jmeter.log
$ grep 'Max memory' jmeter.log
```

For a fixed size, set `-Xms` and `-Xmx` in `JAVA_TOOL_OPTIONS`, for example `-e JAVA_TOOL_OPTIONS="-Xms1g -Xmx1g"`.
`-XX:MaxRAMPercentage` has no effect there, because the JVM reads the entrypoint's own value after `JAVA_TOOL_OPTIONS`.

FIPS tags also set `JAVA_TOOL_OPTIONS`, and set `JDK_JAVA_OPTIONS` to put the BouncyCastle FIPS provider on the boot
class path in approved-only mode. Replacing `JAVA_TOOL_OPTIONS` as shown above keeps the provider; leave
`JDK_JAVA_OPTIONS` unchanged. To read both values:

```bash
$ docker pull dhi.io/jmeter:<tag>
$ docker image inspect --format '{{range .Config.Env}}{{println .}}{{end}}' dhi.io/jmeter:<tag> \
  | grep -E '^(JAVA_TOOL|JDK_JAVA)_OPTIONS='
```

On `-compat` tags, `/entrypoint.sh` sizes the heap as `justb4/jmeter` does: `-Xmn` at 20%, and `-Xms` and `-Xmx` at 80%,
of `MemAvailable` in `/proc/meminfo`, which reports the host's memory rather than the container's limit. Set `JVM_XMN`,
`JVM_XMS` and `JVM_XMX`, in MB, to choose the sizes. The script prints the resulting `JVM_ARGS`:

```bash
$ docker run --rm -v "$PWD:/tests" -e JVM_XMN=128 -e JVM_XMS=512 -e JVM_XMX=512 \
  dhi.io/jmeter:5-compat -n -t /tests/plan.jmx -Jhost=<target-host>
```

### Run a distributed test

A JMeter server, started with `-s`, runs the test plans that a client sends to it over RMI, with its RMI registry on
port 1099. Start two servers on a private network, run the plan from a client on the same network, then remove the
servers:

```bash
$ docker network create jmeter
$ docker run -d --name jmeter-server-1 --network jmeter dhi.io/jmeter:<tag> -s -Jserver.rmi.ssl.disable=true
$ docker run -d --name jmeter-server-2 --network jmeter dhi.io/jmeter:<tag> -s -Jserver.rmi.ssl.disable=true
$ docker run --rm --network jmeter --user "$(id -u):$(id -g)" -v "$PWD:/tests" dhi.io/jmeter:<tag> \
  -n -t /tests/plan.jmx -R jmeter-server-1,jmeter-server-2 -Jserver.rmi.ssl.disable=true \
  -Ghost=<target-host> -l /tests/distributed.jtl -j /tests/distributed.log
$ docker rm -f jmeter-server-1 jmeter-server-2
$ docker network rm jmeter
```

Each server runs the whole plan and sends its results back to the client, so the client's `summary =` line counts 20
samples. `-G` sends a property to the servers, where the plan runs; `-J` sets it on the client only.
`server.rmi.ssl.disable=true` turns off RMI over SSL, which otherwise needs a keystore on the client and every server.
With SSL off, anyone who can reach a server can run test plans on it, so keep the servers on a private network, as here,
and do not publish their ports. For RMI over SSL and other setups, see JMeter's
[remote testing guide](https://jmeter.apache.org/usermanual/remote-test.html).

### Run a test plan as a Kubernetes Job

Store the plan in a ConfigMap and your `dhi.io` credentials in a pull secret:

```bash
$ kubectl create configmap jmeter-plan --from-file=plan.jmx
$ kubectl create secret docker-registry dhi-pull \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

Save this Job as `jmeter-job.yaml`:

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: jmeter
spec:
  backoffLimit: 0
  template:
    spec:
      restartPolicy: Never
      imagePullSecrets:
        - name: dhi-pull
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
      containers:
        - name: jmeter
          image: dhi.io/jmeter:<tag>
          args: ["-n", "-t", "/tests/plan.jmx", "-Jhost=<target-host>"]
          resources:
            limits:
              memory: 1Gi
          volumeMounts:
            - name: plan
              mountPath: /tests
              readOnly: true
      volumes:
        - name: plan
          configMap:
            name: jmeter-plan
```

Run the Job and read the `summary =` line from its log:

```bash
$ kubectl apply -f jmeter-job.yaml
$ kubectl wait --for=condition=complete job/jmeter --timeout=300s
$ kubectl logs job/jmeter
```

The heap is 80% of the 1 GiB memory limit. To keep the results file, mount a volume that UID 65532 can write and pass
`-l` with a path on it.

## Non-hardened images vs. Docker Hardened Images

The `justb4/jmeter` image starts JMeter through the bash script `/entrypoint.sh`, which runs the `jmeter` shell
launcher. Runtime and FIPS tags of this image have no shell, so their entrypoint runs `java` with the launcher's JVM
options and the log file and heap dump paths below, then `-jar /usr/share/jmeter/bin/ApacheJMeter.jar` with
`-Jsearch_paths=/plugins`, `-Juser.classpath=/plugins` and `-Jjmeter.reportgenerator.temp_dir=/tmp/jmeter-report`,
followed by your arguments. The differences from `justb4/jmeter`:

- **User**: `justb4/jmeter` runs as root. This image runs as UID 65532, so mounted files must be readable, and output
  directories writable, by that UID or by the one you pass with `--user`.
- **Entrypoint script**: runtime and FIPS tags have no `/entrypoint.sh` and do not print its `START Running Jmeter` and
  `END Running Jmeter` lines. The `jmeter` and `jmeter-server` launchers in `$JMETER_HOME/bin` need a shell and do not
  run there, so their variables, such as `JMETER_OPTS`, `HEAP` and `JVM_ARGS`, have no effect; pass their options to the
  entrypoint, such as `-s` for server mode. `-compat` tags keep `/entrypoint.sh`.
- **`JMETER_CUSTOM_PLUGINS_FOLDER`**: set to `/plugins`, but runtime and FIPS tags do not read it and always load
  `/plugins`. Mount plugins there, or pass `-Jsearch_paths=<path> -Juser.classpath=<path>`. `justb4/jmeter` copies the
  jars into `lib/ext`; this image loads them where they are mounted, and `lib/ext` is read-only.
- **`JMETER_HOME`**: set to `/opt/apache-jmeter-5.6.3`, which is also the working directory and a link to
  `/usr/share/jmeter`, where JMeter is installed. Runtime and FIPS tags do not read it. The version in the path follows
  the JMeter release, so paths under `/opt/apache-jmeter-5.5` from `justb4/jmeter:5.5` change.
- **`JVM_XMN`, `JVM_XMS` and `JVM_XMX`**: not read on runtime and FIPS tags, which size the heap at 80% of the
  container's memory limit instead of 80% of the host's available memory. Set `-Xmn`, `-Xms` and `-Xmx` in
  `JAVA_TOOL_OPTIONS` instead.
- **Log file**: JMeter writes `jmeter.log` to the working directory, which UID 65532 cannot write. This image writes the
  log to `/tmp/jmeter.log` instead, unless `-j` names another file.
- **Heap dumps**: on an out-of-memory error, the JVM writes its heap dump to `/tmp` instead of the working directory.
- **Relative paths**: relative `-l` and `-o` paths resolve in the read-only working directory. Use absolute paths on a
  mounted volume, as in [Generate the HTML report](#generate-the-html-report). The report generator's temporary files go
  to `/tmp/jmeter-report` instead of a `temp` directory in the working directory.
- **Documentation**: the HTML manual in `docs/` and `printable_docs/` is not included. Read the
  [JMeter user manual](https://jmeter.apache.org/usermanual/index.html) instead.
- **Document parsing**: features that read a response as a document, such as Response Assertion's `Document (text)`
  field, read HTML; other formats, such as PDF or Word files, get JMeter's `Missing tika-app.jar in classpath` message.
  On non-FIPS tags, mount Apache Tika's `tika-app` 3.4.0 jar, the Tika release in `lib/`, in `/plugins`, as in
  [Load plugins](#load-plugins), to read them. The jar bundles non-FIPS BouncyCastle classes, so it is not for FIPS
  tags.
- **FIPS**: `justb4/jmeter` has no FIPS variant. This image adds the FIPS tags described below.

Dev tags, such as `5-dev` or `5-alpine-dev`, run as root and add `bash`, `coreutils`, `findutils` and the system package
manager (`apt` on Debian, `apk` on Alpine). They use the same `java` entrypoint.

Compat tags, such as `5-compat`, `5-alpine-compat` or `5-compat-fips`, keep the `justb4/jmeter` entrypoint. They run as
UID 65532, add `bash`, `grep` and `sed`, with `coreutils` and `gawk` on Debian and busybox's applets on Alpine, and
start `/entrypoint.sh`, which copies the jars from `$JMETER_CUSTOM_PLUGINS_FOLDER` into `$JMETER_HOME/lib/ext`, sets the
heap from `JVM_XMN`, `JVM_XMS` and `JVM_XMX` or from `/proc/meminfo`, prints the `START` and `END` lines, and runs the
`jmeter` launcher, which reads `JMETER_OPTS`. Only UID 65532 can write to `lib/ext`: with `--user` set to another user,
`cp` reports an error for each jar and JMeter runs without those plugins, so leave out `--user` when you mount plugins
on a compat tag.

FIPS tags, such as `5-fips` or `5-alpine-fips`, run JMeter on the Eclipse Temurin 21 JRE with the BouncyCastle FIPS
provider in approved-only mode, which handles the TLS connections of HTTPS requests and refuses algorithms that FIPS 140
does not approve, such as `HmacMD5`. The JRE's SUN provider stays registered for MD5 message digests, which JMeter uses
as the cache key of JSR223 scripts, so `${__digest(MD5,...)}` still returns a hash, computed outside the FIPS module.
The OpenSSL FIPS provider is included for STIG compliance. The image sets `JDK_JAVA_OPTIONS` to enable the provider, so
leave it unchanged.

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
