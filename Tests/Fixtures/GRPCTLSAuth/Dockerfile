FROM python:3.12-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY common.proto acceptance.proto server.py ./
RUN python -m grpc_tools.protoc \
  -I. \
  --python_out=. \
  --grpc_python_out=. \
  common.proto acceptance.proto

EXPOSE 9000
ENTRYPOINT ["python", "server.py"]
