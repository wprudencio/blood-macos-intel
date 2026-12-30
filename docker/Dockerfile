FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        clang \
        lld \
        ca-certificates \
        curl \
        git \
        python3 \
    && rm -rf /var/lib/apt/lists/*

# Blood attempts to run /usr/bin/codesign after linking any Mach-O image.
# Crossing from Linux, provide a no-op here and ad-hoc sign the binary on the Mac.
RUN printf '#!/bin/sh\nexit 0\n' > /usr/bin/codesign \
    && chmod +x /usr/bin/codesign
