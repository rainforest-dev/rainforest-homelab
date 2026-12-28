FROM node:24-slim

WORKDIR /app
COPY package.json package-lock.json ./
# npm installs the 300 MB Claude binary once per libc and links the right one into claude-code.
RUN npm ci --omit=dev --no-audit --no-fund \
  && rm -rf node_modules/@anthropic-ai/claude-code-* ~/.npm
COPY responder.mjs main.mjs ./

# uid 1001 is the board container's user, which writes the owner token readable by itself only.
# `empty` is where Claude runs: nothing to read there, even if it ever got a tool.
RUN useradd --uid 1001 --create-home responder \
  && mkdir -p /state /empty /home/responder/.config/board/local \
  && chown -R responder /state /home/responder
USER responder
ENV HOME=/home/responder

CMD ["node", "main.mjs"]
