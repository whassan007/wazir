import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

export interface QualificationWatchOptions {
  intervalMs?: number;
  workingDir?: string;
  onTrigger?: (reason: 'git_head_changed' | 'runtime_changed' | 'interval') => Promise<void> | void;
  getRuntimeFingerprint?: () => Promise<string>;
}

export class QualificationWatcher {
  private timer: NodeJS.Timeout | undefined;
  private running = false;
  private lastHead: string | undefined;
  private lastRuntimeFingerprint: string | undefined;

  constructor(private readonly options: QualificationWatchOptions = {}) {}

  public start(): void {
    if (this.running) return;
    this.running = true;
    const intervalMs = this.options.intervalMs ?? 30_000;
    this.timer = setInterval(() => {
      void this.checkOnce();
    }, intervalMs);
  }

  public stop(): void {
    this.running = false;
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = undefined;
    }
  }

  public isRunning(): boolean {
    return this.running;
  }

  public async checkOnce(): Promise<'git_head_changed' | 'runtime_changed' | 'interval'> {
    const cwd = this.options.workingDir ?? process.cwd();
    try {
      const { stdout } = await execFileAsync('git', ['rev-parse', 'HEAD'], { cwd });
      const head = stdout.trim();
      if (this.lastHead && head && head !== this.lastHead) {
        this.lastHead = head;
        await this.options.onTrigger?.('git_head_changed');
        return 'git_head_changed';
      }
      this.lastHead = head;
    } catch {
      // Ignore if not a git repo
    }

    if (this.options.getRuntimeFingerprint) {
      const fp = await this.options.getRuntimeFingerprint();
      if (this.lastRuntimeFingerprint && fp !== this.lastRuntimeFingerprint) {
        this.lastRuntimeFingerprint = fp;
        await this.options.onTrigger?.('runtime_changed');
        return 'runtime_changed';
      }
      this.lastRuntimeFingerprint = fp;
    }

    await this.options.onTrigger?.('interval');
    return 'interval';
  }
}
