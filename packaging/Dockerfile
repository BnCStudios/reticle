# The program reticle with fonts and certificates, and nothing else. It takes a release from GitHub, or from FROM_URL:
#   docker build -t reticle packaging
#   docker run --rm --init reticle markdown https://example.org/
FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS files
ARG VERSION=
ARG FROM_URL=
RUN apk add --no-cache ca-certificates-bundle font-dejavu font-liberation
COPY install.sh /install.sh
RUN sh /install.sh --dir /files/usr/bin ${VERSION:+--version "$VERSION"} ${FROM_URL:+--from "$FROM_URL"} \
    && mkdir -p /files/etc/ssl/certs /files/usr/share /files/work \
    && cp /etc/ssl/certs/ca-certificates.crt /files/etc/ssl/certs/ \
    && chmod 1777 /files/work \
    && cp -rL /usr/share/fonts /files/usr/share/ \
    && echo 'reticle:x:10001:10001::/work:/' >/files/etc/passwd

FROM scratch
COPY --from=files /files/ /
USER 10001:10001
WORKDIR /work
ENV HOME=/work PATH=/usr/bin
ENTRYPOINT ["/usr/bin/reticle"]
