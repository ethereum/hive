# xone (xOneRS) execution client: https://xone.sh
# Wraps the published linux/amd64 binary-only image. The default tag is the
# 0.2.10 release, pinned to its digest. There is no arm64 image.
# Override with `--client xone_<tag>` or a hive --config `build_args.tag`.
# Source: https://github.com/xOneSH/xone-rs (tag v0.2.10)
ARG baseimage=docker.io/xonesh/xone
ARG tag=0.2.10@sha256:11749b5f921f525ccea2a27e3bac66322583c08c686baba2e3f8b73fc046aebb

FROM $baseimage:$tag AS builder

FROM debian:trixie-slim

# Re-declare: FROM consumed the first ARG scope.
ARG tag

RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/xone/xone /usr/local/bin/xone

# Genesis mapper, default genesis (discv4/discv5 inject none) and startup script.
ADD mapper.py /mapper.py
ADD default-genesis.json /default-genesis.json
ADD default_xdpos.json /default_xdpos.json
ADD xone.sh /xone.sh

# Enode URL retriever.
ADD enode.sh /hive-bin/enode.sh

# Record the image tag and the release version (vX.Y.Z) from `xone version`.
# The rest of a release binary's version line is a build id, not a git tag on
# https://github.com/xOneSH/xone-rs, so it is left out.
RUN chmod +x /xone.sh /hive-bin/enode.sh /mapper.py \
    && ver=$(/usr/local/bin/xone version 2>/dev/null | head -1 || true) \
    && pub=$(printf '%s\n' "$ver" | sed -n 's|^xone/\(v[0-9][0-9.]*\).*|\1|p' | head -1) \
    && printf 'xonesh/xone:%s %s\n' "${tag%%@*}" "${pub:-unknown}" > /version.txt

EXPOSE 8545 8546 8551 30303 30303/udp

ENTRYPOINT ["/xone.sh"]
