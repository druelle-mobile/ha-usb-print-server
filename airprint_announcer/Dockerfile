FROM alpine:3.25

# See the Dockerfile of the print server about BUILD_VERSION.
ARG BUILD_VERSION=dev
ENV APP_VERSION=${BUILD_VERSION}
RUN echo "Building ${BUILD_VERSION}" \
    && apk upgrade --no-cache \
    && apk add --no-cache avahi ipptool jq tzdata \
    && find /etc/avahi/services -type f -delete

COPY rootfs /
RUN find /usr/local/bin /usr/share/announcer -type f -exec sed -i 's/\r$//' {} + \
    && chmod 0755 /usr/local/bin/announce

LABEL \
    io.hass.version="${BUILD_VERSION}" \
    io.hass.type="app" \
    io.hass.arch="amd64"

CMD ["/usr/local/bin/announce"]
