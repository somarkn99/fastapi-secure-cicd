# FastAPI Secure CI/CD

[![CI](https://github.com/somarkn99/fastapi-secure-cicd/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/somarkn99/fastapi-secure-cicd/actions/workflows/ci.yml)
[![Release](https://github.com/somarkn99/fastapi-secure-cicd/actions/workflows/release.yml/badge.svg)](https://github.com/somarkn99/fastapi-secure-cicd/actions/workflows/release.yml)

A personal DevOps project that takes a small FastAPI service from pull request to a versioned container image. GitHub Actions tests the code, scans the image, and runs a health check before publishing it to [GitHub Container Registry](https://github.com/somarkn99/fastapi-secure-cicd/pkgs/container/fastapi-secure-cicd).

**Build once, release by digest.** The publish job receives the tested image as an artifact. A Git tag such as `v1.0.0` promotes the image for that commit and verifies that its digest stayed the same.

[Run the release](#run-the-release) · [Follow the pipeline](#delivery-pipeline) · [Review the Trivy findings](#investigating-14-high-severity-findings)

## Run the release

With Docker running, start the published Linux AMD64 image. ARM hosts need AMD64 emulation.

```bash
docker run --rm -d --name fastapi-demo \
  --platform linux/amd64 \
  -p 127.0.0.1:8080:8000 \
  ghcr.io/somarkn99/fastapi-secure-cicd:1.0.0

curl -fsS --retry 10 --retry-connrefused --retry-delay 1 http://127.0.0.1:8080/health
```

Expect `{"status":"healthy"}`. Open [Swagger UI](http://127.0.0.1:8080/docs) to explore the API. Stop the demo before using the same port for Compose.

```bash
docker stop fastapi-demo
```

## Build locally with Docker Compose

Use Docker Compose v2 with `--wait` support. This path applies the runtime restrictions in [compose.yaml](compose.yaml), which the standalone command above omits.

```bash
git clone https://github.com/somarkn99/fastapi-secure-cicd.git
cd fastapi-secure-cicd
docker compose up -d --build --wait --wait-timeout 60
curl -fsS http://127.0.0.1:8080/health
```

| Endpoint | Response |
| --- | --- |
| `GET /` | Application name and version |
| `GET /health` | Service health, also used by Docker |
| `GET /docs` | Interactive API documentation |

Set `APP_PORT` (default `8080`) and `IMAGE_TAG` (default `local`) in the shell or a local `.env` file. The tag applies to the locally built image. To change the port, run `APP_PORT=9000 docker compose up -d --build --wait`.

### Check the runtime restrictions

The [Dockerfile](Dockerfile) installs dependencies in a builder stage before copying application code. The runtime stage removes pip, keeps the code owned by root, and runs Uvicorn as UID/GID `10001:10001`. Docker checks `/health` every 30 seconds.

| Compose setting | Purpose |
| --- | --- |
| Read-only root filesystem | Prevent writes to application files |
| 64 MiB tmpfs at `/tmp` with `noexec,nosuid` | Allow temporary writes in a bounded workspace |
| Drop all capabilities and enable `no-new-privileges` | Limit process privileges |
| 256 MiB RAM, 0.5 CPU and 100 PIDs | Bound local resource usage, including threads |
| Loopback port binding | Keep the published port on the local host |
| Log rotation | Retain up to three 10 MB log files |

```bash
docker compose exec api id
docker compose exec api grep -E 'CapEff|NoNewPrivs' /proc/1/status
docker compose exec api touch /tmp/probe
docker compose exec api touch /app/probe
```

Expect UID 10001, zero effective capabilities and `NoNewPrivs: 1`. The write to `/tmp` should succeed. The final command should fail with `Read-only file system`.

```bash
docker compose down
```

## Delivery pipeline

```mermaid
flowchart TD
    A[Pull request, main push or manual run] --> B[Ruff]
    A --> C[pytest]
    A --> D[Gitleaks]
    A --> E[Trivy dependencies]
    A --> F[Semgrep]
    B --> G[Build image]
    C --> G
    D --> G
    E --> G
    F --> G
    G --> H[Trivy image scan]
    H --> I[Compose smoke test]
    I -->|Push to main only| J[Transfer tested image]
    J --> K[Publish to GHCR]
    L[Git version tag] --> M[Resolve commit image]
    K --> M
    M --> N[Tag and verify digest]
```

| Event | Workflow behavior |
| --- | --- |
| Pull request targeting `main` or manual CI run | Validate code and image without publishing |
| Push to `main` | Run the checks and publish the tested image as `latest` and `sha-<full-commit-sha>` |
| Push a stable Git tag such as `v1.0.0` | Resolve the corresponding commit image, add the `1.0.0` tag and compare digests |

The [CI workflow](.github/workflows/ci.yml) runs five jobs in parallel. Ruff checks style and formatting. pytest checks successful requests, unknown routes and unsupported methods. Gitleaks looks for exposed credentials. Trivy scans dependencies. Semgrep checks the application against Python and OWASP Top Ten rules.

Once all five pass, Buildx builds the runtime image. Trivy scans it before Compose starts the service. The smoke test checks the JSON status returned by `/health`. Only the publish job in this workflow can write packages.

The [release workflow](.github/workflows/release.yml) needs the commit image to exist in GHCR. Wait for publication on `main` before pushing a version tag. Delivery ends at the registry.

### Verify the first release

The published `1.0.0` image and its source commit image resolved to the same digest. Check the versioned image independently with Docker Buildx.

```bash
docker buildx imagetools inspect ghcr.io/somarkn99/fastapi-secure-cicd:1.0.0 \
  --format '{{.Manifest.Digest}}'
```

Recorded digest for `1.0.0`:

```text
sha256:a6fc49367f95df0c115e457722fac5d7df427a248919221ebbb56c2400eec9e8
```

## Investigating 14 high-severity findings

The dependency scan passed, but the image scan failed. Local scans of the application image and its `python:3.13-slim` base returned the same advisory IDs. Checking pip's bundled dependencies explained why three Python packages appeared in the report despite being absent from the application requirements.

The fix upgraded selected Debian packages, including glibc, OpenSSL and zstd, and removed pip from the runtime stage. The builder still uses pip to install dependencies.

| Local Trivy results | Before | After |
| --- | ---: | ---: |
| High-severity Debian findings | 9 | 0 |
| High-severity Python findings | 5 | 0 |
| Critical findings | 0 | 0 |

These counts reflect package findings with available fixes at the time of testing. One advisory can affect multiple packages. New advisories can change the result. The same threshold applies in CI.

```bash
trivy image --platform linux/amd64 --scanners vuln \
  --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 \
  ghcr.io/somarkn99/fastapi-secure-cicd:1.0.0
```

## Local development

From the repository root, use Python 3.13 and a POSIX shell.

```bash
python3.13 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
python -m pytest
ruff check .
ruff format --check .
python -m uvicorn app.main:app --reload
```

The development server listens on [localhost:8000](http://localhost:8000). Tests run in process without starting Uvicorn.

## Repository guide

| File | Responsibility |
| --- | --- |
| [app/main.py](app/main.py) | FastAPI routes |
| [tests/test_main.py](tests/test_main.py) | Four API tests |
| [pyproject.toml](pyproject.toml) | pytest and Ruff configuration |
| [requirements.txt](requirements.txt) and [requirements-dev.txt](requirements-dev.txt) | Runtime packages and development tools |
| [Dockerfile](Dockerfile) and [.dockerignore](.dockerignore) | Image stages and build context |
| [compose.yaml](compose.yaml) | Local runtime configuration |
| [ci.yml](.github/workflows/ci.yml) and [release.yml](.github/workflows/release.yml) | Validation, publication and release promotion |
