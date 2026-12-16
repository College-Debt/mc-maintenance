FROM docker:cli

RUN apk add --no-cache \
    curl \
    jq \
    tzdata

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY lib/ /usr/local/lib/mc-maintenance/

RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/lib/mc-maintenance/*.sh

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
