import { beforeEach, describe, expect, test } from "bun:test";
import { IdleSuspender } from "../src/idle.ts";

let now = 0;
let calls = 0;
let fail = false;
const make = (idleMs = 600_000) =>
  new IdleSuspender(idleMs, async () => {
    calls++;
    if (fail) throw new Error("api down");
  }, "agent-demo/alert-receiver", () => now);
const alert = (idle: IdleSuspender) => {
  idle.alertStarted();
  idle.alertFinished();
};

beforeEach(() => {
  now = 0;
  calls = 0;
  fail = false;
});

describe("IdleSuspender", () => {
  test("does nothing before the first alert", async () => {
    now = 10_000_000;
    expect(await make().tick()).toBe(false);
    expect(calls).toBe(0);
  });

  test("suspends once after the delay", async () => {
    const idle = make();
    alert(idle);
    now = 599_999;
    expect(await idle.tick()).toBe(false);
    now = 600_000;
    expect(await idle.tick()).toBe(true);
    now = 2_000_000;
    expect(await idle.tick()).toBe(false);
    expect(calls).toBe(1);
  });

  test("a new alert restarts the delay", async () => {
    const idle = make();
    alert(idle);
    now = 500_000;
    alert(idle);
    now = 900_000;
    expect(await idle.tick()).toBe(false);
    now = 1_100_000;
    expect(await idle.tick()).toBe(true);
  });

  test("waits while an alert is in flight", async () => {
    const idle = make();
    idle.alertStarted();
    now = 5_000_000;
    expect(await idle.tick()).toBe(false);
    idle.alertFinished();
    now = 5_600_000;
    expect(await idle.tick()).toBe(true);
  });

  test("retries a failed suspend", async () => {
    const idle = make();
    alert(idle);
    now = 600_000;
    fail = true;
    expect(await idle.tick()).toBe(false);
    fail = false;
    expect(await idle.tick()).toBe(true);
    expect(calls).toBe(2);
  });

  test("0 disables it", async () => {
    const idle = make(0);
    alert(idle);
    now = 10_000_000;
    expect(await idle.tick()).toBe(false);
  });
});
