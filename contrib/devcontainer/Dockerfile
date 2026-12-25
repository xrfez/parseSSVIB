# A minimal build-and-test environment for parseSSVIB: what its CI uses, and clang.
# Ubuntu 24.04, gcc, clang (for the libFuzzer target), Nim with its bundled atlas and nimble, and nph.
# See README.md in this folder. tests/tcontainer.nim keeps it in step with .github/workflows/ci.yml.
FROM ubuntu:24.04

ARG NIM_VERSION=2.4.4
# The sha256 of nim-lang.org's archive for each architecture: change both with NIM_VERSION.
ARG NIM_SHA256_X64=8b6b8f7c633d2dd90051dbf22ab3b7cbac24a59d33dcf9a6426dceac2ac4ecd2
ARG NIM_SHA256_ARM64=b951de829180147c75f53cc253b0e10129a538d986de26d11096412612df879b
ARG USERNAME=dev
ARG USER_UID=1000
ARG USER_GID=1000
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends \
      build-essential ca-certificates curl git xz-utils clang libclang-rt-18-dev \
 && rm -rf /var/lib/apt/lists/*

# Nim from nim-lang.org's release archive (x86-64 or arm64).
RUN arch=$(dpkg --print-architecture) \
 && case "$arch" in amd64) a=linux_x64 sum=$NIM_SHA256_X64 ;; arm64) a=linux_arm64 sum=$NIM_SHA256_ARM64 ;; *) echo "no Nim archive for $arch" >&2; exit 1 ;; esac \
 && curl -fsSL --retry 10 --retry-delay 30 --retry-max-time 300 --retry-all-errors \
      -o /tmp/nim.tar.xz "https://nim-lang.org/download/nim-${NIM_VERSION}-${a}.tar.xz" \
 && echo "${sum}  /tmp/nim.tar.xz" | sha256sum --check --strict - \
 && mkdir -p /opt/nim && tar -xJf /tmp/nim.tar.xz -C /opt/nim --strip-components=1 && rm /tmp/nim.tar.xz
ENV PATH=/opt/nim/bin:$PATH

# nph, the formatter: `nim fmt`, and the test that checks the formatting. On x86-64 only: the archive
# 0.7.0 offers for arm64 holds an x86-64 program, so there the test leaves the check to CI.
ARG NPH_VERSION=0.7.0
ARG NPH_SHA256=1a01337e704e18471cf5d584547ff82ce92cb54df1e44b25c5027c73cc67479f
RUN if [ "$(dpkg --print-architecture)" = amd64 ]; then \
      curl -fsSL --retry 10 --retry-delay 30 --retry-max-time 300 --retry-all-errors \
        -o /tmp/nph.tar.gz "https://github.com/arnetheduck/nph/releases/download/v${NPH_VERSION}/nph-linux_x64.tar.gz" \
      && echo "${NPH_SHA256}  /tmp/nph.tar.gz" | sha256sum --check --strict - \
      && tar -xzf /tmp/nph.tar.gz -C /usr/local/bin --no-same-owner nph && rm /tmp/nph.tar.gz \
      && nph --version; \
    fi

# A user of its own (Ubuntu 24.04's image has `ubuntu` at 1000: replaced).
RUN (userdel -r ubuntu 2>/dev/null || true) \
 && groupadd -o --gid "${USER_GID}" "${USERNAME}" \
 && useradd -o --uid "${USER_UID}" --gid "${USER_GID}" -m -s /bin/bash "${USERNAME}"
# A repository on a Windows drive shows up in here as root's: without this git refuses it and the
# dependencies it has just fetched ("dubious ownership").
RUN git config --system --add safe.directory '*'
USER ${USERNAME}
