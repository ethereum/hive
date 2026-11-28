# xone (xOneRS) execution client: https://xone.sh
# Wraps the published binary-only image. Select a version with --client xone_<tag>.
ARG baseimage=docker.io/xonesh/xone
ARG tag=latest

FROM $baseimage:$tag AS builder

FROM debian:trixie-slim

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

RUN chmod +x /xone.sh /hive-bin/enode.sh /mapper.py \
    && /usr/local/bin/xone version | head -1 | sed -e 's|^xone/||' > /version.txt

EXPOSE 8545 8546 8551 30303 30303/udp

ENTRYPOINT ["/xone.sh"]
