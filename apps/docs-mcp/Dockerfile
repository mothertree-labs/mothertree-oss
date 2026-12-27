FROM python:3.15.3-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY server.py ./

RUN useradd --system --no-create-home --uid 10001 docs-mcp
USER 10001:10001

EXPOSE 8765

CMD ["python", "server.py"]
