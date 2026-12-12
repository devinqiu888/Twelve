FROM node:24-bookworm-slim
WORKDIR /srv
COPY Backend/ ./Backend/
RUN npm ci --prefix Backend/NAS --omit=dev --ignore-scripts --no-audit --no-fund
ENV DATA_DIR=/data PORT=8787 HOST=0.0.0.0
RUN mkdir -p /data && chown node:node /data
USER node
EXPOSE 8787
CMD ["node", "Backend/NAS/server.mjs"]
