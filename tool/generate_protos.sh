#!/bin/sh
# Regenerate Dart protobuf and gRPC bindings from the official Haveno protos.
#
# Requires: protoc and protoc-gen-dart on PATH.
# Tested with protoc 36.1 and protoc_plugin 25.1.0 (protobuf runtime 6.1.0).
set -eu
cd "$(dirname "$0")/.."
protoc -I tool/proto --dart_out=grpc:lib/src/protobuf \
  tool/proto/pb.proto tool/proto/grpc.proto
