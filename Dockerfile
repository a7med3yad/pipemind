FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Create non-root user
RUN groupadd --gid 10001 pipemind && \
    useradd --uid 10001 --gid 10001 --create-home --shell /bin/bash pipemind

# Install Python dependencies first for layer caching
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

# Copy application source
COPY agents ./agents
COPY catalogs ./catalogs
COPY config ./config
COPY core ./core
COPY examples ./examples
COPY sandbox ./sandbox
COPY services ./services
COPY check_sandbox.py run_graph.py pyproject.toml ./

# Create writable runtime directories
RUN mkdir -p data/uploads data/processed outputs/experiments outputs/artifacts outputs/reports logs tracking && \
    chown -R pipemind:pipemind /app

USER pipemind

EXPOSE 8000 8001

HEALTHCHECK --interval=30s --timeout=10s --start-period=15s --retries=3 \
    CMD ["python", "-m", "services.healthcheck"]

CMD ["python", "-m", "services.container_entrypoint"]
