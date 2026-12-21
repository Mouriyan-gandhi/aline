FROM python:3.12-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app
COPY catalog ./catalog

# Account data and upload bytes are stored in external PostgreSQL.
ENV SEED_DEMO_QUESTIONS=0 ALINE_AUTH_MODE=supabase

EXPOSE 8080
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8080"]

