#!/usr/bin/env node
import { startWazirV3Cluster } from '../packages/core/dist/src/v3/daemonCluster.js';

const cluster = await startWazirV3Cluster({
  govPort: Number(process.env.WAZIR_GOV_PORT ?? 4801),
  orchPort: Number(process.env.WAZIR_ORCH_PORT ?? 4800),
  verPort: Number(process.env.WAZIR_VER_PORT ?? 4802),
});

console.log(
  JSON.stringify({
    status: 'ready',
    govUrl: cluster.govUrl,
    orchUrl: cluster.orchUrl,
    verUrl: cluster.verUrl,
  }),
);

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, async () => {
    await cluster.close();
    process.exit(0);
  });
}
