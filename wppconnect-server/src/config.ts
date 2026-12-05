import dotenv from 'dotenv';

import { ServerOptions } from './types/ServerOptions';

// Loading is optional; deployment environment variables keep precedence.
dotenv.config({ override: false });
const env = process.env;

function envNumber(name: string, fallback: number): number {
  const value = env[name];
  if (!value) return fallback;

  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function envBool(name: string, fallback: boolean): boolean {
  const value = env[name];
  if (value === undefined) return fallback;
  return value === '1' || value.toLowerCase() === 'true';
}

export default {
  secretKey: env.SECRET_KEY || 'THISISMYSECURETOKEN',
  host: env.HOST || 'http://localhost',
  port: env.PORT || '21465',
  deviceName: 'WppConnect',
  poweredBy: 'WPPConnect-Server',
  startAllSession: true,
  tokenStoreType: env.TOKEN_STORE_TYPE || 'file',
  maxListeners: envNumber('MAX_LISTENERS', 15),
  customUserDataDir: env.CUSTOM_USER_DATA_DIR || './userDataDir/',
  webhook: {
    url: env.WEBHOOK_URL || null,
    allowedUrls: (env.WEBHOOK_ALLOWED_URLS || '')
      .split(',')
      .map((url) => url.trim())
      .filter(Boolean),
    autoDownload: true,
    retryAttempts: envNumber('WEBHOOK_RETRY_ATTEMPTS', 3),
    retryDelay: envNumber('WEBHOOK_RETRY_DELAY', 5000),
    requestTimeout: envNumber('WEBHOOK_REQUEST_TIMEOUT', 30000),
    // Bytes; media larger than this is not inlined as base64 (0 = no limit).
    autoDownloadMaxSize: envNumber('WEBHOOK_AUTO_DOWNLOAD_MAX_SIZE', 0),
    uploadS3: false,
    // Por padrão NÃO marca as mensagens como lidas automaticamente ao chegarem pelo webhook:
    // quem decide quando uma conversa foi lida é o cliente, ao abri-la explicitamente (envia
    // seu próprio /send-seen nesse momento). Sem isto, toda mensagem nova já chegava "vista"
    // no celular, mesmo sem o usuário ter aberto a conversa.
    readMessage: envBool('WEBHOOK_READ_MESSAGE', false),
    allUnreadOnStart: false,
    listenAcks: true,
    onPresenceChanged: true,
    onParticipantsChanged: true,
    onReactionMessage: true,
    onPollResponse: true,
    onRevokedMessage: true,
    onLabelUpdated: true,
    onSelfMessage: false,
    // status@broadcast NÃO fica ignorado: é como o LiteZapp recebe os Status de outros
    // contatos em tempo real (mesmo canal de mensagens comuns), em vez de só descobri-los
    // sob demanda consultando o armazenamento interno do WhatsApp Web, que fica vazio até
    // a própria aba de Status ser "acordada" no navegador (por isso às vezes não carregava).
    ignore: [],
  },
  websocket: {
    autoDownload: false,
    uploadS3: false,
  },
  chatwoot: {
    allowedUrls: (env.CHATWOOT_ALLOWED_URLS || '')
      .split(',')
      .map((url) => url.trim())
      .filter(Boolean),
    sendQrCode: true,
    sendStatus: true,
  },
  archive: {
    enable: false,
    waitTime: 10,
    daysToArchive: 45,
  },
  log: {
    level: 'warn',
    logger: ['console', 'file'],
  },
  createOptions: {
    puppeteerOptions: {
      executablePath: process.env.PUPPETEER_EXECUTABLE_PATH || undefined,
      protocolTimeout: 0,
      defaultViewport: null,
      ignoreDefaultArgs: ['--enable-automation', '--mute-audio'],
    },
    headless: true, // lz-janela
    browserArgs: [
      '--disable-renderer-accessibility',
      '--disable-notifications',
      '--window-position=-2400,-2400',
      '--window-size=1000,700',
      '--disable-blink-features=AutomationControlled',
      '--disable-background-timer-throttling',
      '--disable-renderer-backgrounding',
      '--disable-backgrounding-occluded-windows',
      '--disable-features=CalculateNativeWinOcclusion,IntensiveWakeUpThrottling,UseEcoQoSForBackgroundProcess,OptimizationHints,AutofillServerCommunication,Translate,BackForwardCache,HardwareMediaKeyHandling',
      '--disable-ipc-flooding-protection',
      '--disable-hang-monitor',
      '--disable-component-update',
      '--disable-breakpad',
      '--disable-domain-reliability',
      '--no-default-browser-check',
      '--no-pings',
      // lz-chamadas: áudio e microfone das ligações
      '--use-fake-ui-for-media-stream',
      '--autoplay-policy=no-user-gesture-required',
      ...(process.env.LZ_USER_AGENT
        ? ['--user-agent=' + process.env.LZ_USER_AGENT]
        : []),
      ...(process.env.LZ_PROXY === '1'
        ? ['--proxy-server=http://127.0.0.1:21471']
        : []),
      '--no-sandbox',
      '--aggressive-cache-discard',
      '--disable-cache',
      '--disable-application-cache',
      '--disable-offline-load-stale-cache',
      '--disk-cache-size=0',
      '--disable-background-networking',
      '--disable-default-apps',
      '--disable-extensions',
      '--disable-sync',
      '--disable-dev-shm-usage',
      '--disable-gpu',
      '--disable-translate',
      '--hide-scrollbars',
      '--metrics-recording-only',
      '--no-first-run',
      '--safebrowsing-disable-auto-update',
      '--ignore-certificate-errors',
      '--ignore-ssl-errors',
      '--ignore-certificate-errors-spki-list',
    ],
    linkPreviewApiServers: null,
  },
  mapper: {
    enable: false,
    prefix: 'tagone-',
  },
  db: {
    mongodbDatabase: env.MONGODB_DATABASE || 'tokens',
    mongodbCollection: env.MONGODB_COLLECTION || '',
    mongodbUser: env.MONGODB_USER || '',
    mongodbPassword: env.MONGODB_PASSWORD || '',
    mongodbHost: env.MONGODB_HOST || '',
    mongoIsRemote: true,
    mongoURLRemote: env.MONGO_URL_REMOTE || '',
    mongodbPort: envNumber('MONGODB_PORT', 27017),
    redisHost: env.REDIS_HOST || 'localhost',
    redisPort: envNumber('REDIS_PORT', 6379),
    redisPassword: env.REDIS_PASSWORD || '',
    redisDb: envNumber('REDIS_DB', 0),
    redisPrefix: env.REDIS_PREFIX || 'docker',
  },
  aws_s3: {
    region: 'sa-east-1' as any,
    access_key_id: null,
    secret_key: null,
    defaultBucketName: null,
    endpoint: null,
    forcePathStyle: null,
  },
} as unknown as ServerOptions;

// lz-headless

// lz-mudo
