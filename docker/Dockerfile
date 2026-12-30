# Test/build environment for nginx-upload-module (RED OS 8.0c base).
# The module and nginx are compiled later inside the running container
# (see build-and-test.sh); this image only carries the toolchain.
ARG BASE_IMAGE=registry.red-soft.ru/redos8c/ubi:latest
FROM ${BASE_IMAGE}

# RED OS repo files with repo3.red-soft.ru as first mirror and sslverify=0
# (some mirrors serve a certificate chain not verifiable with the CA shipped
# in the image; package integrity stays enforced by gpgcheck=1 with the
# RED SOFT key baked into the base image).
COPY RedOS-Base.repo RedOS-Updates.repo mirrors-base.txt mirrors-updates.txt /etc/yum.repos.d/

RUN dnf -y install \
      gcc make tar gzip curl which \
      procps-ng shadow-utils \
      openssl openssl-devel pcre2-devel zlib-devel python3 \
    && dnf clean all
# zlib-devel resolves to zlib-ng-compat-devel on RED OS 8 - expected.

WORKDIR /src
CMD ["sleep", "infinity"]
