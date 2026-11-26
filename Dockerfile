# Backend API image (FastAPI + 5-agent LangGraph workflow)
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    HF_HOME=/opt/hf-cache

WORKDIR /app

# System packages for psycopg2 / PDF libs, plus curl for the healthcheck
RUN apt-get update && apt-get install -y --no-install-recommends \
        gcc \
        g++ \
        libpq-dev \
        curl \
    && rm -rf /var/lib/apt/lists/*

# CPU-only PyTorch first. The default PyPI build bundles CUDA (~5 GB) and
# would fill a small EC2 disk; the CPU build is a fraction of that.
RUN pip install --index-url https://download.pytorch.org/whl/cpu torch

# Python dependencies (cached unless requirements.txt changes)
COPY requirements.txt .
RUN pip install -r requirements.txt

# Bake the embedding model into the image so the first evaluation
# doesn't stall on a ~420 MB download.
RUN python -c "from sentence_transformers import SentenceTransformer; SentenceTransformer('sentence-transformers/all-mpnet-base-v2')"

# Application code
COPY . .

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD curl -fsS http://localhost:8000/health || exit 1

CMD ["uvicorn", "api.main:app", "--host", "0.0.0.0", "--port", "8000"]
