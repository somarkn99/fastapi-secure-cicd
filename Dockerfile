# syntax=docker/dockerfile:1

# ==========================================
# Stage 1: Build dependencies
# ==========================================
FROM python:3.13-slim AS builder

WORKDIR /build

COPY requirements.txt .

RUN --mount=type=cache,target=/root/.cache/pip \
    python -m pip install \
    --prefix=/install \
    -r requirements.txt


# ==========================================
# Stage 2: Runtime
# ==========================================
FROM python:3.13-slim AS runtime

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

# Apply targeted OS security updates
RUN apt-get update && \
    apt-get install -y --no-install-recommends --only-upgrade \
    libc6 \
    libc-bin \
    libssl3t64 \
    openssl \
    openssl-provider-legacy \
    libzstd1 && \
    rm -rf /var/lib/apt/lists/*

# Remove unnecessary runtime package manager
RUN python -m pip uninstall -y pip

WORKDIR /app

RUN groupadd --gid 10001 appgroup && \
    useradd --uid 10001 \
    --gid appgroup \
    --no-create-home \
    --shell /usr/sbin/nologin \
    appuser

COPY --from=builder /install /usr/local

COPY app/ ./app/

USER 10001:10001

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s \
    --start-period=10s --retries=3 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]

CMD ["python", "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]