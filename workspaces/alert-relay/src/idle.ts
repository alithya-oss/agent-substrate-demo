// Agent Substrate v1.0.1 has no idle suspend of its own: the relay suspends the actor once,
// idleMs after the last alert, and not while an alert is still being handled.
import { log } from "./log.ts";

export class IdleSuspender {
  private lastAlert: number | null = null; // null: nothing woke the actor since the last suspend
  private inFlight = 0;
  private busy = false;

  constructor(
    private readonly idleMs: number,
    private readonly suspend: () => Promise<void>,
    private readonly target: string,
    private readonly clock: () => number = () => performance.now(),
  ) {}

  alertStarted(): void {
    this.inFlight++;
    this.lastAlert = this.clock();
  }

  alertFinished(): void {
    this.inFlight--;
    this.lastAlert = this.clock();
  }

  /** Suspends if idle long enough. Resolves true when a suspend was made. */
  async tick(): Promise<boolean> {
    const last = this.lastAlert;
    if (this.idleMs <= 0 || this.busy || this.inFlight > 0 || last === null || this.clock() - last < this.idleMs) {
      return false;
    }
    this.busy = true;
    try {
      await this.suspend();
    } catch (err) {
      log("error", `suspend of ${this.target} failed, will retry: ${(err as Error).message}`);
      return false;
    } finally {
      this.busy = false;
    }
    if (this.lastAlert === last) this.lastAlert = null; // no alert arrived during the suspend
    log("info", `suspended ${this.target} after ${Math.round(this.idleMs / 1000)} s without an alert`);
    return true;
  }
}
