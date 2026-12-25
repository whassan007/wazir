#!/usr/bin/env bash
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then echo 'Run with sudo' >&2; exit 1; fi
UNIT=/etc/systemd/system/fleet-routing-lfm3.service
BACKUP=/home/wael/fleet-backup/fleet-routing-lfm3.service.pre-thinking-off.bak
mkdir -p /home/wael/fleet-backup
chown wael:wael /home/wael/fleet-backup
if [ ! -f "$BACKUP" ]; then cp "$UNIT" "$BACKUP"; fi
python3 - "$UNIT" <<'PY'
import sys, shlex, pathlib
unit_path = pathlib.Path(sys.argv[1])
lines = unit_path.read_text().splitlines()
out = []
for line in lines:
    if line.startswith('ExecStart='):
        parts = shlex.split(line[len('ExecStart='):])
        cleaned = []
        i = 0
        while i < len(parts):
            tok = parts[i]
            if tok == '--reasoning':
                i += 2; continue
            if tok.startswith('--reasoning='):
                i += 1; continue
            if tok == '--chat-template-kwargs':
                i += 2; continue
            if tok.startswith('--chat-template-kwargs='):
                i += 1; continue
            cleaned.append(tok)
            i += 1
        cleaned.extend(['--reasoning', 'off', '--chat-template-kwargs', '{"enable_thinking":false}'])
        out.append('ExecStart=' + ' '.join(shlex.quote(p) for p in cleaned))
    else:
        out.append(line)
unit_path.write_text('\n'.join(out) + '\n')
PY
chmod 644 "$UNIT"
systemctl daemon-reload
systemctl restart fleet-routing-lfm3.service
ready=0
for i in $(seq 1 60); do
  code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18010/health || echo 000)
  if [ "$code" = "200" ]; then ready=1; break; fi
  sleep 1
done
if [ "$ready" -ne 1 ]; then echo 'Health check failed after 60s' >&2; exit 1; fi
resp=$(curl -fsS -H 'Content-Type: application/json' -d '{"model":"lfm3","messages":[{"role":"user","content":"Fix typo in README.md"}],"max_tokens":16}' http://127.0.0.1:18010/v1/chat/completions)
python3 -c 'import sys, json; d=json.loads(sys.stdin.read()); c=d["choices"][0]["message"]["content"]; assert c.strip() and "<tool_call>" not in c, repr(c); print("OK:", c.strip())' <<< "$resp"