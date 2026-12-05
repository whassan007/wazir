import { describe, it, expect } from 'vitest';
import { execFileSync } from 'node:child_process';
import {
  buildExecutableCommandPreview,
  quotePosixArg,
  quotePowerShellArg,
  validateShellCommand,
} from '../src/commandBuilder.js';

describe('Command Builder & Shell/Clipboard Validation', () => {
  it('builds comment-free, properly quoted POSIX and PowerShell commands', () => {
    const preview = buildExecutableCommandPreview({
      executable: 'npm',
      arguments: ['run', 'typecheck'],
      workingDirectory: '/tmp/my project dir',
    });
    expect(preview.posix).toBe("cd '/tmp/my project dir' && npm run typecheck");
    expect(preview.powershell).toBe("Set-Location -LiteralPath '/tmp/my project dir'; & npm run typecheck");
    expect(validateShellCommand(preview.posix).valid).toBe(true);
  });

  it('rejects inline comments, markdown, NBSP, placeholders, trailing &, and unsupported wa commands', () => {
    expect(validateShellCommand('wa doctor --json && npm run typecheck # comment').valid).toBe(false);
    expect(validateShellCommand('# In ~/Code/llm-fleet.json: do something').valid).toBe(false);
    expect(validateShellCommand('```bash\nwa doctor\n```').valid).toBe(false);
    expect(validateShellCommand('$ wa doctor --json').valid).toBe(false);
    expect(validateShellCommand('wa doctor\u00A0--json').valid).toBe(false);
    expect(validateShellCommand('wa optimize inspect <incident-id>').valid).toBe(false);
    expect(validateShellCommand('wa doctor --json &').valid).toBe(false);
    expect(validateShellCommand('wa nonexistent-subcommand --json').valid).toBe(false);
  });

  it('executes generated non-destructive commands cleanly in interactive Zsh (with NO_INTERACTIVE_COMMENTS) and Bash', () => {
    const preview = buildExecutableCommandPreview({
      executable: process.execPath,
      arguments: ['-e', 'console.log("wazir-ok")'],
      workingDirectory: process.cwd(),
    });
    expect(validateShellCommand(preview.posix, { checkLocalPaths: true }).valid).toBe(true);

    const zshOut = execFileSync('zsh', ['-c', `unsetopt interactivecomments; ${preview.posix}`], {
      encoding: 'utf8',
    }).trim();
    expect(zshOut).toBe('wazir-ok');

    const bashOut = execFileSync('bash', ['-c', preview.posix], {
      encoding: 'utf8',
    }).trim();
    expect(bashOut).toBe('wazir-ok');
  });

  it('escapes single quotes in POSIX and PowerShell arguments', () => {
    expect(quotePosixArg("it's")).toBe("'it'\\''s'");
    expect(quotePowerShellArg("it's")).toBe("'it''s'");
  });
});
