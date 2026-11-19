FROM python:3.11-slim

WORKDIR /app

# cache-bust: 2026-06-15
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    libexpat1 \
    libgdal-dev \
    libgeos-dev \
    gdal-bin \
    libproj-dev \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY backend/ ./backend/
COPY data/ ./data/

# Railway injects $PORT; default to 8000 for local docker runs
ENV PORT=8000

CMD ["sh", "-c", "uvicorn backend.main:app --host 0.0.0.0 --port $PORT"]
