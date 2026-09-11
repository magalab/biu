# gRPC TLS + metadata-auth fixture

This fixture is an external acceptance service for Biu. It intentionally uses a
short-lived private CA, so the CA certificate must be explicitly supplied to a
client. It must not be added to the macOS system trust store.

The service exposes:

- strict TLS on port `9000`;
- `Authenticated`, which requires the authorization value supplied through
  `BIU_FIXTURE_AUTHORIZATION`;
- `Invalid`, which returns `INVALID_ARGUMENT`;
- initial/trailing metadata, including `x-biu-acceptance` trailers;
- `ServerStream`, which emits ten messages and observes client cancellation;
- `Imported`, which exercises the imported `common.proto`, enum, and oneof fields.

The credential above is a fixture-only value and is not a production secret.

## Run locally or on a configured test host

Run these commands from this directory after copying it to the remote host:

```sh
./generate-certs.sh certs localhost 127.0.0.1
export BIU_FIXTURE_AUTHORIZATION="<local-test-authorization>"
docker build -t biu-grpc-tls-auth:latest .
docker run -d \
  --name biu-grpc-tls-auth \
  --restart unless-stopped \
  -p 19004:9000 \
  -e BIU_FIXTURE_AUTHORIZATION \
  -v "$PWD/certs:/certs:ro" \
  biu-grpc-tls-auth:latest
```

When the container port is published locally, the service is available as:

```text
https://localhost:19004
```

Use `certs/ca.crt` with `grpcurl -cacert` for strict certificate verification.
The Biu request editor can use this fixture by selecting the PEM CA in the gRPC
TLS trust section. The same CA is applied to schema reflection and RPC calls;
certificate hostname verification remains enabled.
The private key, generated certificate material, and `certs/` directory must
remain outside Git.
