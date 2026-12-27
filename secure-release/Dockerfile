FROM node:22-alpine
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
COPY bin ./bin
USER node
ENTRYPOINT ["node", "bin/export.js"]
