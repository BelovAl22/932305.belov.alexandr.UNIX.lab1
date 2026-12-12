FROM ubuntu:24.04

COPY concurrent.sh /usr/local/bin/concurrent.sh
RUN chmod +x /usr/local/bin/concurrent.sh

VOLUME /data

CMD ["/usr/local/bin/concurrent.sh"]
