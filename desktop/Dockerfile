# Build from the repository root: docker build -f desktop/Dockerfile .
FROM node:24-slim AS web
WORKDIR /web
COPY desktop/web/package.json desktop/web/package-lock.json ./
RUN npm ci
COPY desktop/web ./
RUN npm run build

FROM python:3.12-slim
# For the experimental weather radio.
RUN apt-get update -q && apt-get install -yq --no-install-recommends rtl-sdr multimon-ng \
    && rm -rf /var/lib/apt/lists/*
COPY desktop/requirements.txt /tmp/
RUN pip install --no-cache-dir -r /tmp/requirements.txt
COPY tools/testmesh /app/tools/testmesh
COPY desktop/run.py /app/desktop/
COPY desktop/data /app/desktop/data
COPY desktop/station /app/desktop/station
COPY --from=web /web/dist /app/desktop/web/dist
COPY LICENSE /app/
RUN useradd --create-home station && install -d -m 700 -o station -g station /home/station/.decentral-ia
USER station
WORKDIR /app/desktop
VOLUME /home/station/.decentral-ia
ENV PYTHONUNBUFFERED=1
ENTRYPOINT ["python", "run.py", "--browser", "--port", "8080"]
