FROM python:3.12-slim

WORKDIR /app
COPY gemini_proxy.py /app/gemini_proxy.py

ENV HOST=0.0.0.0
ENV PORT=8080
ENV GEMINI_DEFAULT_MODEL=gemini-3.5-flash-lite
EXPOSE 8080

CMD ["python", "gemini_proxy.py"]
