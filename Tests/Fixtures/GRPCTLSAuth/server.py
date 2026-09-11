import os
import time
from concurrent import futures

import grpc

import acceptance_pb2
import acceptance_pb2_grpc
import common_pb2


AUTHORIZATION = os.environ["BIU_FIXTURE_AUTHORIZATION"]


def response(value, kind, *, note=None, code=None, shared=None, tags=None):
    result = acceptance_pb2.EchoResponse(
        value=value,
        kind=kind,
        tags=tags or ["tls", "metadata", "fixture"],
        shared=shared or common_pb2.Shared(source="fixture", trace_id="biu-tls-auth"),
    )
    if note is not None:
        result.note = note
    elif code is not None:
        result.code = code
    return result


class AcceptanceServicer(acceptance_pb2_grpc.AcceptanceServicer):
    def _trailer(self, context, value):
        context.set_trailing_metadata((("x-biu-acceptance", value),))

    def _require_auth(self, context):
        metadata = {key.lower(): value for key, value in context.invocation_metadata()}
        if metadata.get("authorization") != AUTHORIZATION:
            self._trailer(context, "auth-rejected")
            context.abort(grpc.StatusCode.UNAUTHENTICATED, "authentication required")

    def Unary(self, request, context):
        self._trailer(context, "unary-ok")
        return response(
            request.value,
            acceptance_pb2.EchoResponse.RESULT_OK,
            note="strict TLS and trailers verified",
            shared=request.shared,
        )

    def Authenticated(self, request, context):
        self._require_auth(context)
        self._trailer(context, "auth-verified")
        return response(
            request.value,
            acceptance_pb2.EchoResponse.RESULT_AUTHENTICATED,
            note="metadata authentication verified",
            shared=request.shared,
        )

    def ServerStream(self, request, context):
        self._trailer(context, "stream-complete")
        for index in range(1, 11):
            if not context.is_active():
                return
            time.sleep(0.25)
            if not context.is_active():
                return
            yield response(
                f"{request.value}-{index}",
                acceptance_pb2.EchoResponse.RESULT_STREAM_ITEM,
                note=f"stream item {index}",
                shared=request.shared,
                tags=["tls", "stream", str(index)],
            )

    def Invalid(self, request, context):
        self._trailer(context, "invalid-argument")
        context.abort(grpc.StatusCode.INVALID_ARGUMENT, "fixture invalid argument")

    def Imported(self, request, context):
        self._trailer(context, "import-ok")
        return response(
            request.value,
            acceptance_pb2.EchoResponse.RESULT_OK,
            code=200,
            shared=request.shared,
        )


def main():
    port = int(os.environ.get("GRPC_PORT", "9000"))
    with open("/certs/server.crt", "rb") as certificate:
        certificate_chain = certificate.read()
    with open("/certs/server.key", "rb") as private_key:
        private_key_bytes = private_key.read()

    credentials = grpc.ssl_server_credentials(((private_key_bytes, certificate_chain),))
    server = grpc.server(futures.ThreadPoolExecutor(max_workers=8))
    acceptance_pb2_grpc.add_AcceptanceServicer_to_server(AcceptanceServicer(), server)
    bound_port = server.add_secure_port(f"[::]:{port}", credentials)
    if bound_port == 0:
        raise RuntimeError(f"unable to bind TLS port {port}")
    server.start()
    print(f"gRPC TLS auth fixture listening on {port}", flush=True)
    try:
        while True:
            time.sleep(86_400)
    except KeyboardInterrupt:
        server.stop(grace=0).wait()


if __name__ == "__main__":
    main()
