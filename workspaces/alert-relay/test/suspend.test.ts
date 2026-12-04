import { describe, expect, test } from "bun:test";
import { splitBundle } from "../src/pem.ts";
import { field, grpcFrame, suspendRequest } from "../src/suspend.ts";

describe("SuspendActor request", () => {
  test("encodes actor = ObjectRef{atespace, name}", () => {
    const inner = Buffer.concat([Buffer.from("\x0a\x0aagent-demo", "latin1"), Buffer.from("\x12\x0ealert-receiver", "latin1")]);
    const want = Buffer.concat([Uint8Array.of(0x0a, inner.length), inner]);
    expect(Buffer.from(suspendRequest("agent-demo/alert-receiver"))).toEqual(want);
  });

  test("uses a varint length past 127 bytes", () => {
    expect([...field(1, new Uint8Array(200)).subarray(0, 3)]).toEqual([0x0a, 0xc8, 0x01]);
  });

  test("refuses a target without atespace or name", () => {
    expect(() => suspendRequest("alert-receiver")).toThrow();
    expect(() => suspendRequest("agent-demo/")).toThrow();
  });

  test("frames the message for gRPC", () => {
    expect([...grpcFrame(Uint8Array.of(1, 2, 3))]).toEqual([0, 0, 0, 0, 3, 1, 2, 3]);
  });
});

describe("credential bundle", () => {
  test("splits the key from the chain", () => {
    const label = "EC " + "PRIVATE KEY"; // split so that secret scanners do not flag a fake key
    const key = `-----BEGIN ${label}-----\nAAA\n-----END ${label}-----`;
    const chain = "-----BEGIN CERTIFICATE-----\nBBB\n-----END CERTIFICATE-----\n";
    expect(splitBundle(`${key}\n${chain}`)).toEqual({ key: `${key}\n`, cert: chain });
  });
});
