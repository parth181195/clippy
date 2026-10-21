export class Incognito {
  private active = false;
  private timer: NodeJS.Timeout | null = null;
  private endsAt: number | null = null;
  private autoDisableMs: number;
  private onChange: (on: boolean) => void;

  constructor(autoDisableSecs: number, onChange: (on: boolean) => void) {
    this.autoDisableMs = autoDisableSecs * 1000;
    this.onChange = onChange;
  }

  isActive(): boolean {
    return this.active;
  }

  /** When auto-resume fires (ms epoch), null when off. */
  resumesAt(): number | null {
    return this.endsAt;
  }

  toggle(): boolean {
    if (!this.active) {
      this.active = true;
      this.endsAt = Date.now() + this.autoDisableMs;
      this.timer = setTimeout(() => {
        this.active = false;
        this.timer = null;
        this.endsAt = null;
        this.onChange(false);
      }, this.autoDisableMs);
    } else {
      this.active = false;
      this.endsAt = null;
      if (this.timer) {
        clearTimeout(this.timer);
        this.timer = null;
      }
    }
    this.onChange(this.active);
    return this.active;
  }
}
