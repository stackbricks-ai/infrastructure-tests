# The image in which the GitLab jobs run.
FROM anchore/syft:latest AS syft
FROM anchore/grype:latest AS grype
FROM docker:cli
RUN apk add --no-cache bash curl jq
COPY --from=syft /syft /usr/local/bin/syft
COPY --from=grype /grype /usr/local/bin/grype
COPY cosign /usr/local/bin/cosign
# The list of known weaknesses is stored in the image. Downloading it in every job took minutes.
# Rebuild this image every day: Grype refuses a list that is more than five days old.
ENV GRYPE_DB_CACHE_DIR=/grype-db GRYPE_DB_AUTO_UPDATE=false GRYPE_CHECK_FOR_APP_UPDATE=false
RUN grype db update
