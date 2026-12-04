// SuspendActor on the Agent Substrate API: one unary gRPC call over HTTP/2 and mTLS.
// The request is encoded by hand (two strings), so there is no protobuf or gRPC dependency.
import { connect } from "node:http2";
import { readFileSync } from "node:fs";
import type { Config } from "./config.ts";
import { splitBundle } from "./pem.ts";

export const SUSPEND_PATH = "/substrate.ateapi.v1.Control/SuspendActor";

/** One length-delimited protobuf field (wire type 2). */
export function field(number: number, value: Uint8Array): Uint8Array {
  const length: number[] = [];
  let n = value.length;
  do {
    let byte = n & 0x7f;
    n >>>= 7;
    if (n) byte |= 0x80;
    length.push(byte);
  } while (n);
  return Buffer.concat([Uint8Array.of((number << 3) | 2), Uint8Array.from(length), value]);
}

/** SuspendActorRequest{actor: ObjectRef{atespace = 1, name = 2}}. */
export function suspendRequest(target: string): Uint8Array {
  const slash = target.indexOf("/");
  if (slash <= 0 || slash === target.length - 1) throw new Error(`ACTOR_TARGET must be <atespace>/<actor>, got ${target}`);
  const enc = new TextEncoder();
  const ref = Buffer.concat([field(1, enc.encode(target.slice(0, slash))), field(2, enc.encode(target.slice(slash + 1)))]);
  return field(1, ref);
}

/** gRPC message frame: not compressed, 4-byte big-endian length, message. */
export function grpcFrame(message: Uint8Array): Uint8Array {
  const head = Buffer.alloc(5);
  head.writeUInt32BE(message.length, 1);
  return Buffer.concat([head, message]);
}

/** Suspending an already suspended actor is a success (grpc-status 0). */
export function suspendActor(cfg: Config): Promise<void> {
  const { key, cert } = splitBundle(readFileSync(cfg.certPath, "utf8"));
  const ca = readFileSync(cfg.caPath, "utf8");
  return new Promise((resolve, reject) => {
    const client = connect(`https://${cfg.apiTarget}`, { key, cert, ca, servername: cfg.apiServerName });
    const fail = (err: Error) => {
      client.destroy();
      reject(err);
    };
    client.on("error", fail);
    const req = client.request({
      ":method": "POST",
      ":path": SUSPEND_PATH,
      "content-type": "application/grpc",
      te: "trailers",
    });
    // The control plane answers once the snapshot is uploaded.
    req.setTimeout(300_000, () => fail(new Error("SuspendActor timed out")));
    let httpStatus = 0;
    let grpcStatus: string | undefined;
    let grpcMessage = "";
    const read = (headers: Record<string, unknown>) => {
      if (headers["grpc-status"] !== undefined) grpcStatus = String(headers["grpc-status"]);
      if (headers["grpc-message"] !== undefined) grpcMessage = decodeURIComponent(String(headers["grpc-message"]));
    };
    req.on("response", (headers) => {
      httpStatus = Number(headers[":status"]);
      read(headers); // trailers-only answer on error
    });
    req.on("trailers", read);
    req.on("data", () => {}); // SuspendActorResponse is not needed
    req.on("error", fail);
    req.on("end", () => {
      client.close();
      if (httpStatus === 200 && grpcStatus === "0") resolve();
      else reject(new Error(`SuspendActor: HTTP ${httpStatus}, grpc-status ${grpcStatus ?? "missing"} ${grpcMessage}`.trim()));
    });
    req.end(grpcFrame(suspendRequest(cfg.actorTarget)));
  });
}
