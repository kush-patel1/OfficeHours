FROM python:3.12-slim

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .
RUN mkdir -p /app/data && chmod 777 /app/data

ENV PORT=3000
ENV SECRET_KEY=officehours-dev-secret
EXPOSE 3000

# Shell form so $PORT (injected by Render/Fly/Railway) is honored; 3000 locally.
CMD gunicorn --bind 0.0.0.0:${PORT:-3000} app:app
