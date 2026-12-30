# Build images pinned by digest (multi-arch index), so a build always uses the same toolchain.
# To update: docker buildx imagetools inspect node:22-bookworm (and php:8.3-cli), take the Digest.
NODE_IMAGE=${NODE_IMAGE:-node:22-bookworm@sha256:9e8b1147e80ab337b0f2f41bfac690fea276ca07260da6131096cee403152d63}
PHP_IMAGE=${PHP_IMAGE:-php:8.3-cli@sha256:aafe21201943a8a6e497ddfb471e2ce68ada76adede38c7d61fede8918b24319}
