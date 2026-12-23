# Changing "version" in config.yaml changes BUILD_VERSION, which invalidates the
# Docker cache and forces the latest Alpine 3.24 packages to be downloaded.

# SpliX with JBIG support, for Samsung printers.
FROM alpine:3.25 AS splix
RUN apk add --no-cache cups-dev g++ make xz
COPY drivers/build-splix.sh /
RUN sh /build-splix.sh

# Next stage: installs the driver packages of drivers/packages.tsv and builds the catalog.
# Only their filters and PPD files go to the final image: HPLIP alone needs Python and
# many libraries.
FROM alpine:3.25 AS drivers
ARG BUILD_VERSION=dev
COPY drivers /drivers
RUN echo "Building ${BUILD_VERSION}" \
    && apk upgrade --no-cache \
    && apk add --no-cache cups cups-client cups-filters python3 \
        $(awk '$1 == "add" { print $2 }' /drivers/packages.tsv)
COPY --from=splix /out/ /usr/lib/cups/filter/
RUN python3 /drivers/build-catalog.py /catalog \
    && for package in $(awk '$1 == "add" { print $2 }' /drivers/packages.tsv); do \
        apk info -v | grep "^$package-[0-9]"; \
    done > /catalog/packages.txt

FROM alpine:3.25
ARG BUILD_VERSION=dev
ENV APP_VERSION=${BUILD_VERSION}
RUN echo "Building ${BUILD_VERSION}" \
    && apk upgrade --no-cache \
    && apk add --no-cache \
        'cups>=2.4.21' \
        cups-client \
        cups-filters \
        ghostscript \
        jq \
        su-exec \
        tzdata

COPY --from=drivers /etc/hp/hplip.conf /etc/hp/hplip.conf
COPY --from=drivers /catalog /usr/share/print-server/drivers
COPY rootfs /
RUN sh /usr/share/print-server/prepare-image.sh

LABEL \
    io.hass.version="${BUILD_VERSION}" \
    io.hass.type="app" \
    io.hass.arch="amd64"

CMD ["/usr/local/bin/print-server"]
