import { z } from 'zod';

const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().min(1).max(65535).default(4000),
  APP_NAME: z.string().min(1).default('CodePilot AI API'),
  APP_URL: z.string().url().default('http://localhost:4000'),
  FRONTEND_ORIGIN: z.string().url().default('http://localhost:3000'),
  DATABASE_URL: z
    .string()
    .min(1)
    .refine((val) => val.startsWith('mysql://'), {
      message: 'DATABASE_URL must be a valid mysql:// connection string',
    }),
  SESSION_SECRET: z
    .string()
    .min(32, 'SESSION_SECRET must be at least 32 characters long')
    .default('dev-only-insecure-session-secret-change-in-production-001'),
  SESSION_TTL_HOURS: z.coerce.number().int().min(1).max(168).default(12),
  REFRESH_TOKEN_TTL_DAYS: z.coerce.number().int().min(1).max(90).default(14),
  COOKIE_DOMAIN: z.string().optional().default(''),
  COOKIE_SECURE: z
    .enum(['true', 'false'])
    .optional()
    .transform((v) => (v === undefined ? undefined : v === 'true')),
  RATE_LIMIT_LOGIN_MAX: z.coerce.number().int().min(1).max(1000).default(10),
  RATE_LIMIT_LOGIN_WINDOW_MS: z.coerce.number().int().min(1000).default(900_000),
  RATE_LIMIT_REGISTER_MAX: z.coerce.number().int().min(1).max(1000).default(5),
  RATE_LIMIT_REGISTER_WINDOW_MS: z.coerce.number().int().min(1000).default(900_000),
  MAX_REQUEST_BODY_BYTES: z.coerce.number().int().min(1024).default(1_048_576),
  LOG_LEVEL: z.enum(['fatal', 'error', 'warn', 'info', 'debug', 'trace', 'silent']).default('info'),
  OTEL_ENABLED: z
    .enum(['true', 'false'])
    .default('false')
    .transform((v) => v === 'true'),
  OTEL_SERVICE_NAME: z.string().min(1).default('codepilot-ai-backend'),
  OTEL_EXPORTER_OTLP_ENDPOINT: z.string().optional().default(''),

  // Phase 2: GitHub App Integration
  GITHUB_MODE: z.enum(['live', 'fixture']).default('fixture'),
  GITHUB_APP_ID: z.string().optional().default(''),
  GITHUB_APP_SLUG: z.string().optional().default('codepilot-ai-sandbox'),
  GITHUB_APP_PRIVATE_KEY: z.string().optional().default(''),
  GITHUB_WEBHOOK_SECRET: z.string().default('dev-only-github-webhook-secret-change-me'),

  // Phase 2: AWS SQS, S3, and Worker Controls (bounded for 1 GiB t3a.micro / db.t3.micro)
  DB_POOL_LIMIT: z.coerce.number().int().min(1).max(20).optional(),
  AWS_REGION: z.string().default('us-east-1'),
  SQS_ENDPOINT_URL: z.string().optional().default(''),
  SQS_QUEUE_URL: z.string().optional().default(''),
  SQS_DLQ_URL: z.string().optional().default(''),
  S3_ENDPOINT_URL: z.string().optional().default(''),
  S3_ARTIFACTS_BUCKET: z.string().optional().default(''),
  WORKER_CONCURRENCY: z.coerce.number().int().min(1).max(16).default(1),
  WORKER_POLL_INTERVAL_MS: z.coerce.number().int().min(200).max(60_000).default(2000),
  WORKER_VISIBILITY_TIMEOUT_SEC: z.coerce.number().int().min(30).max(900).default(120),
  WORKER_JOB_TIMEOUT_MS: z.coerce.number().int().min(5_000).max(600_000).default(90_000),
  WORKER_HEARTBEAT_FILE: z.string().min(1).default('/tmp/codepilot-worker-heartbeat'),
  MAX_INDEX_FILES: z.coerce.number().int().min(1).max(2000).default(250),
  MAX_INDEX_TOTAL_BYTES: z.coerce.number().int().min(1024).max(52_428_800).default(5_242_880),
  MAX_PR_DIFF_BYTES: z.coerce.number().int().min(1024).max(5_242_880).default(524_288),

  // Phase 2: Provider-Agnostic AI Infrastructure
  AI_DEFAULT_PROVIDER: z.enum(['mock', 'openai', 'anthropic', 'bedrock']).default('mock'),
  OPENAI_API_KEY: z.string().optional().default(''),
  OPENAI_MODEL: z.string().default('gpt-4.1-mini'),
  ANTHROPIC_API_KEY: z.string().optional().default(''),
  ANTHROPIC_MODEL: z.string().default('claude-sonnet-4-20250514'),
  BEDROCK_MODEL_ID: z.string().default('anthropic.claude-3-5-sonnet-20241022-v2:0'),
  AI_REQUEST_TIMEOUT_MS: z.coerce.number().int().min(1000).max(120_000).default(30_000),
  AI_MAX_REQUEST_COST_USD: z.coerce.number().min(0.01).max(50).default(1.0),
});

export type AppEnv = Omit<z.infer<typeof envSchema>, 'COOKIE_SECURE' | 'DB_POOL_LIMIT'> & {
  COOKIE_SECURE: boolean;
  DB_POOL_LIMIT: number;
};

let cachedEnv: AppEnv | null = null;

export function getEnv(): AppEnv {
  if (cachedEnv) {
    return cachedEnv;
  }

  const parsed = envSchema.safeParse({
    ...process.env,
    DATABASE_URL:
      process.env.DATABASE_URL ??
      (process.env.NODE_ENV === 'production'
        ? undefined
        : 'mysql://codepilot:codepilot_dev_password@127.0.0.1:3306/codepilot_ai'),
  });

  if (!parsed.success) {
    const details = parsed.error.issues
      .map((issue) => `${issue.path.join('.')}: ${issue.message}`)
      .join('; ');
    throw new Error(`Invalid environment configuration: ${details}`);
  }

  if (parsed.data.NODE_ENV === 'production' && parsed.data.SESSION_SECRET.startsWith('dev-only-')) {
    throw new Error('SESSION_SECRET must be explicitly configured in production');
  }

  cachedEnv = {
    ...parsed.data,
    COOKIE_SECURE: parsed.data.COOKIE_SECURE ?? parsed.data.NODE_ENV === 'production',
    DB_POOL_LIMIT: parsed.data.DB_POOL_LIMIT ?? (parsed.data.NODE_ENV === 'production' ? 5 : 10),
  };

  return cachedEnv;
}

export function resetEnvCacheForTesting(): void {
  cachedEnv = null;
}
