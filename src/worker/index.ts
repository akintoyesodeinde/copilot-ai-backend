import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { getEnv } from '@/config/env';
import { disconnectPrisma } from '@/shared/database/prisma';
import { getLogger } from '@/shared/logging/logger';
import { runWorkerTick } from '@/modules/jobs/application/worker-engine';

if (fs.existsSync('.env')) {
  process.loadEnvFile('.env');
}

const workerId = `codepilot-worker-${os.hostname()}-${process.pid}`;
let shuttingDown = false;

function writeHeartbeat(heartbeatFile: string): void {
  try {
    const mem = process.memoryUsage();
    const dir = path.dirname(heartbeatFile);
    if (!fs.existsSync(dir)) {
      fs.mkdirSync(dir, { recursive: true });
    }
    fs.writeFileSync(
      heartbeatFile,
      JSON.stringify({
        workerId,
        pid: process.pid,
        rssMb: Math.round((mem.rss / 1024 / 1024) * 10) / 10,
        heapUsedMb: Math.round((mem.heapUsed / 1024 / 1024) * 10) / 10,
        updatedAt: new Date().toISOString(),
      }),
      'utf8',
    );
  } catch {
    // Heartbeat write failure is non-fatal; Docker HEALTHCHECK surfaces staleness
  }
}

async function main(): Promise<void> {
  const env = getEnv();
  const logger = getLogger().child({ workerId });

  logger.info(
    {
      concurrency: env.WORKER_CONCURRENCY,
      dbPoolLimit: env.DB_POOL_LIMIT,
      jobTimeoutMs: env.WORKER_JOB_TIMEOUT_MS,
      pollIntervalMs: env.WORKER_POLL_INTERVAL_MS,
      githubMode: env.GITHUB_MODE,
      aiDefaultProvider: env.AI_DEFAULT_PROVIDER,
    },
    'Starting CodePilot AI independent background worker process',
  );

  writeHeartbeat(env.WORKER_HEARTBEAT_FILE);

  const handleShutdown = (signal: string) => {
    if (shuttingDown) return;
    shuttingDown = true;
    logger.info({ signal }, 'Worker received shutdown signal; draining active tasks');
  };

  process.once('SIGTERM', () => handleShutdown('SIGTERM'));
  process.once('SIGINT', () => handleShutdown('SIGINT'));

  while (!shuttingDown) {
    try {
      const stats = await runWorkerTick(workerId);
      writeHeartbeat(env.WORKER_HEARTBEAT_FILE);
      if (stats.recovered > 0 || stats.outboxDispatched > 0 || stats.messagesProcessed > 0) {
        logger.info(stats, 'Worker tick processed asynchronous workload');
      }
    } catch (error) {
      logger.error({ err: error }, 'Worker tick encountered unexpected error');
    }

    if (!shuttingDown) {
      await new Promise((resolve) => setTimeout(resolve, env.WORKER_POLL_INTERVAL_MS));
    }
  }

  try {
    if (fs.existsSync(env.WORKER_HEARTBEAT_FILE)) {
      fs.unlinkSync(env.WORKER_HEARTBEAT_FILE);
    }
  } catch {
    // Ignore cleanup errors on shutdown
  }

  await disconnectPrisma();
  logger.info('CodePilot AI background worker stopped cleanly');
  process.exit(0);
}

main().catch((error) => {
  console.error('Fatal worker startup error:', error);
  process.exit(1);
});
