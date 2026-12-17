#!/usr/bin/env bash
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# Adapted from the /__cacert_entrypoint.sh of the Eclipse Temurin images
# (https://github.com/adoptium/containers). When USE_SYSTEM_CA_CERTS is set it
# adds the system CA store and the certificates mounted under /certificates to
# the JVM trust store before running the command. On the fips-dev images the
# JVM trusts the BCFKS store named in JDK_JAVA_OPTIONS, which keytool reads and
# writes through the BouncyCastle FIPS provider.

set -e

TMPDIR=${TMPDIR:-/tmp}

# JDK truststore location
JRE_CACERTS_PATH=$JAVA_HOME/lib/security/cacerts
keytool_store=()

read -r -a jdk_java_options <<< "${JDK_JAVA_OPTIONS:-}"
bcfks_store=
bcfks=
for opt in "${jdk_java_options[@]}"; do
    case $opt in
        -Djavax.net.ssl.trustStoreType=BCFKS) bcfks=1 ;;
        -Djavax.net.ssl.trustStore=*) bcfks_store=${opt#*=} ;;
    esac
done
bcfips_provider=()
if [ -n "$bcfks" ] && [ -n "$bcfks_store" ]; then
    JRE_CACERTS_PATH=$bcfks_store
    bcfips_provider=(-providerpath /usr/lib/bouncycastle/current/bc-fips.jar
        -providerclass org.bouncycastle.jcajce.provider.BouncyCastleFipsProvider)
    keytool_store=(-storetype BCFKS "${bcfips_provider[@]}")
else
    bcfks=
fi

# Opt-in is only activated if the environment variable is set
if [ -n "$USE_SYSTEM_CA_CERTS" ]; then

    if [ ! -w "$TMPDIR" ]; then
        echo "Using additional CA certificates requires write permissions to $TMPDIR. Cannot create truststore."
        exit 1
    fi

    # Figure out whether we can write to the JVM truststore. If we can, we'll add the certificates there. If not,
    # we'll use a temporary truststore.
    if [ ! -w "$JRE_CACERTS_PATH" ]; then
        # We cannot write to the JVM truststore, so we create a temporary one
        JRE_CACERTS_PATH_NEW=$(mktemp)
        echo "Using a temporary truststore at $JRE_CACERTS_PATH_NEW"
        cp "$JRE_CACERTS_PATH" "$JRE_CACERTS_PATH_NEW"
        JRE_CACERTS_PATH=$JRE_CACERTS_PATH_NEW
        # If we use a custom truststore, we need to make sure that the JVM uses it. JDK_JAVA_OPTIONS already names
        # the BCFKS store and is read after JAVA_TOOL_OPTIONS, so the override goes at its end.
        if [ -n "$bcfks" ]; then
            export JDK_JAVA_OPTIONS="${JDK_JAVA_OPTIONS} -Djavax.net.ssl.trustStore=${JRE_CACERTS_PATH}"
        else
            export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS} -Djavax.net.ssl.trustStore=${JRE_CACERTS_PATH} -Djavax.net.ssl.trustStorePassword=changeit"
        fi
    fi

    tmp_store=$(mktemp)

    # Copy full system CA store to a temporary location
    trust extract --overwrite --format=java-cacerts --filter=ca-anchors --purpose=server-auth "$tmp_store" > /dev/null

    # Add the system CA certificates to the JVM truststore.
    if [ -n "$bcfks" ]; then
        keytool -importkeystore -srckeystore "$tmp_store" -srcstoretype JKS -srcstorepass changeit \
            -destkeystore "$JRE_CACERTS_PATH" -deststoretype BCFKS -deststorepass changeit -noprompt \
            "${bcfips_provider[@]}" > /dev/null
    else
        keytool -importkeystore -destkeystore "$JRE_CACERTS_PATH" -srckeystore "$tmp_store" -srcstorepass changeit -deststorepass changeit -noprompt > /dev/null
    fi

    # Clean up the temporary truststore
    rm -f "$tmp_store"

    # Import the additional certificate into JVM truststore
    for i in /certificates/*crt; do
        if [ ! -f "$i" ]; then
            continue
        fi
        tmp_dir=$(mktemp -d)
        BASENAME=$(basename "$i" .crt)

        # We might have multiple certificates in the file. Split this file into single files. The reason is that
        # `keytool` does not accept multi-certificate files
        csplit -s -z -b %02d.crt -f "$tmp_dir/$BASENAME-" "$i" '/-----BEGIN CERTIFICATE-----/' '{*}'

        for crt in "$tmp_dir/$BASENAME"-*; do
            # Extract the Common Name (CN) and Serial Number from the certificate
            CN=$(openssl x509 -in "$crt" -noout -subject -nameopt -space_eq | sed -n 's/^.*CN=\([^,]*\).*$/\1/p')
            SERIAL=$(openssl x509 -in "$crt" -noout -serial | sed -n 's/^serial=\(.*\)$/\1/p')

            # Check if the certificate is already in the JVM truststore by fingerprint. This prevents
            # failures on container restart when the certificate was added to the system CA store in a
            # previous run and is now being re-imported via keytool -importkeystore.
            FINGERPRINT=$(openssl x509 -in "$crt" -noout -fingerprint -sha256 2>/dev/null | cut -d'=' -f2)
            if [ -n "$FINGERPRINT" ] && keytool -list -keystore "$JRE_CACERTS_PATH" -storepass changeit "${keytool_store[@]}" -v 2>/dev/null | grep -qiF "$FINGERPRINT"; then
                echo "Certificate with CN=$CN is already in the JVM truststore, skipping"
                continue
            fi

            # Check if an alias with the CN already exists in the keystore
            ALIAS=$CN
            if keytool -list -keystore "$JRE_CACERTS_PATH" -storepass changeit "${keytool_store[@]}" -alias "$ALIAS" >/dev/null 2>&1; then
                # If the CN already exists, append the serial number to the alias
                ALIAS="${CN}_${SERIAL}"
            fi

            echo "Adding certificate with alias $ALIAS to the JVM truststore"

            # Add the certificate to the JVM truststore
            keytool -import -noprompt -alias "$ALIAS" -file "$crt" -keystore "$JRE_CACERTS_PATH" -storepass changeit "${keytool_store[@]}" >/dev/null
        done
        rm -rf "$tmp_dir"
    done

    # Add additional certificates to the system CA store. This requires write permissions to several system
    # locations, which is not possible in a container with read-only filesystem and/or non-root container.
    if [ "$(id -u)" -eq 0 ]; then

        # Copy certificates from /certificates to the system truststore, but only if the directory exists and is not empty.
        # The reason why this is not part of the opt-in is because it leaves open the option to mount certificates at the
        # system location, for whatever reason.
        if [ -d /certificates ] && [ "$(ls -A /certificates 2>/dev/null)" ]; then
            mkdir -p /usr/local/share/ca-certificates
            cp -La /certificates/* /usr/local/share/ca-certificates/
        fi
        update-ca-certificates
    else
        # If we are not root, we cannot update the system truststore. That's bad news for tools like `curl` and `wget`,
        # but since the JVM is the primary focus here, we can live with that.
        true
    fi
fi

# Let's provide a variable with the correct path for tools that want or need to use it
export JRE_CACERTS_PATH

exec "$@"
