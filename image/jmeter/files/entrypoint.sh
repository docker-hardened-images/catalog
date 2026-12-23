#!/bin/bash
# justb4/jmeter's entrypoint contract: plugin jars from $JMETER_CUSTOM_PLUGINS_FOLDER are copied into
# lib/ext, the heap is sized from available memory unless JVM_XMN, JVM_XMS or JVM_XMX is set, and the
# arguments go to the jmeter launcher. Like upstream, a failed plugin copy does not stop the run.

if [ -d "${JMETER_CUSTOM_PLUGINS_FOLDER}" ]; then
  for plugin in "${JMETER_CUSTOM_PLUGINS_FOLDER}"/*.jar; do
    [ -e "${plugin}" ] || continue
    cp "${plugin}" "${JMETER_HOME}/lib/ext"
  done
fi

set -e
freeMem=$(awk '/MemAvailable/ { print int($2/1024) }' /proc/meminfo)
[[ -z ${JVM_XMN} ]] && JVM_XMN=$((freeMem / 10 * 2))
[[ -z ${JVM_XMS} ]] && JVM_XMS=$((freeMem / 10 * 8))
[[ -z ${JVM_XMX} ]] && JVM_XMX=$((freeMem / 10 * 8))
export JVM_ARGS="-Xmn${JVM_XMN}m -Xms${JVM_XMS}m -Xmx${JVM_XMX}m"
# The working directory is read-only for the image's user: the log file and heap dumps go to /tmp,
# and -j still sets another log file.
export JMETER_OPTS="-Djmeter.logfile=/tmp/jmeter.log -XX:HeapDumpPath=/tmp ${JMETER_OPTS:-}"

echo "START Running Jmeter on $(date)"
echo "JVM_ARGS=${JVM_ARGS}"
echo "jmeter args=$*"
EXTRA_ARGS=-Dlog4j2.formatMsgNoLookups=true
echo "jmeter ALL ARGS=${EXTRA_ARGS} $*"
jmeter ${EXTRA_ARGS} -Jjmeter.reportgenerator.temp_dir=/tmp/jmeter-report "$@"
echo "END Running Jmeter on $(date)"
