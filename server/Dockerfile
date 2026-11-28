FROM python:3.12-alpine
WORKDIR /app
COPY subwallet_sync_server.py .
ENV SUBWALLET_DATA=/data SUBWALLET_PORT=8787
VOLUME ["/data"]
EXPOSE 8787
CMD ["python3", "-u", "subwallet_sync_server.py"]
