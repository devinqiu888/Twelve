FROM node:24-bookworm-slim
WORKDIR /app
ENV DATA_DIR=/data PORT=8788
RUN install -d -m 0700 -o node -g node /data
COPY shared/ ./shared/
COPY docker/ ./docker/
USER node
EXPOSE 8788
CMD ["node", "docker/server.mjs"]
