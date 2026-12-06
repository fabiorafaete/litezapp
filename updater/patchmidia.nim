## patchmidia.nim - Código TypeScript injetado no wppconnect-server para o envio e o download de mídia com progresso.
## PATCH_PROXY_TS      -> src/lzProxy.ts      (servidor: túnel local que conta os bytes enviados à mídia)
## PATCH_PROGRESSO_TS  -> src/lzProgresso.ts  (regra: bytes -> porcentagem/fase e aviso ao aplicativo)
## PATCH_ENVIO_LOCAL_TS e PATCH_DOWNLOAD_TS   -> fim de src/controller/deviceController.ts

const
  MARCA_MIDIA* = "midiaV4"   ## força recompilação do código de mídia quando atualizado

  PATCH_PROXY_TS* = """
import * as http from 'http';
import * as net from 'net';

type Tunel = { up: net.Socket; midia: boolean };

const MIDIA = /^(mmg[^.]*\.whatsapp\.net|[^.]+\.cdn\.whatsapp\.net)$/i;

const abertos = new Map<number, Tunel>();
let fechadosMidia = 0;
let seq = 0;
let servidor: http.Server | null = null;
let escutando = false;

export function lzProxyAtivo(): boolean {
  return escutando;
}

export function lzBytesMidia(): number {
  let t = fechadosMidia;
  for (const x of abertos.values()) if (x.midia) t += x.up.bytesWritten;
  return t;
}

function destruir(...s: Array<net.Socket | undefined>): void {
  for (const x of s) {
    try {
      if (x && !x.destroyed) x.destroy();
    } catch (e) {}
  }
}

function aoConectar(req: http.IncomingMessage, cliente: net.Socket, cabeca: Buffer): void {
  cliente.on('error', () => undefined);
  const m = /^\[?([^\]]+?)\]?:(\d{1,5})$/.exec(String(req.url || ''));
  if (!m) {
    try { cliente.end('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n'); } catch (e) {}
    return;
  }
  const host = m[1];
  const porta = Number(m[2]);
  const midia = porta === 443 && MIDIA.test(host);
  const id = ++seq;
  let feito = false;
  let conectou = false;
  const up = net.connect({ host, port: porta });

  const encerrar = () => {
    if (feito) return;
    feito = true;
    if (abertos.delete(id) && midia) fechadosMidia += up.bytesWritten;
    destruir(up, cliente);
  };

  abertos.set(id, { up, midia });
  up.setNoDelay(true);
  cliente.setNoDelay(true);
  up.on('error', () => {
    if (!feito && !conectou) {
      try { cliente.end('HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n'); } catch (e) {}
    }
    encerrar();
  });
  up.on('close', encerrar);
  up.on('end', () => { try { cliente.end(); } catch (e) {} });
  cliente.on('close', encerrar);
  cliente.on('end', () => { try { up.end(); } catch (e) {} });

  up.once('connect', () => {
    if (feito) return;
    conectou = true;
    try {
      up.setKeepAlive(true, 30000);
      cliente.setKeepAlive(true, 30000);
      cliente.write('HTTP/1.1 200 Connection Established\r\n\r\n');
      if (cabeca && cabeca.length) up.write(cabeca);
      cliente.pipe(up);
      up.pipe(cliente);
    } catch (e) {
      encerrar();
    }
  });
}

export function lzIniciarProxy(porta: number = 21471, host: string = '127.0.0.1'): Promise<boolean> {
  if (servidor) return Promise.resolve(escutando);
  return new Promise((resolve) => {
    let resolvido = false;
    const fim = (ok: boolean) => { if (!resolvido) { resolvido = true; resolve(ok); } };
    try {
      const s = http.createServer((rq, rs) => {
        try { rs.writeHead(405, { Connection: 'close' }); rs.end(); } catch (e) {}
      });
      s.on('connect', aoConectar);
      s.on('clientError', (_e: any, sock: net.Socket) => { try { sock.destroy(); } catch (e) {} });
      s.on('error', (e: any) => {
        escutando = false;
        try { console.error('[lzProxy] erro: ' + String(e?.message || e)); } catch (e2) {}
        fim(false);
      });
      s.on('close', () => { escutando = false; });
      s.listen(porta, host, () => { escutando = true; fim(true); });
      s.keepAliveTimeout = 0;
      servidor = s;
    } catch (e) {
      fim(false);
    }
  });
}

if (process.env.LZ_PROXY === '1') {
  lzIniciarProxy(Number(process.env.LZ_PROXY_PORT || 21471)).catch(() => undefined);
}
"""

  PATCH_PROGRESSO_TS* = "import * as proxy from './lzProxy';\n\nexport const LZ_MIDIA_VER = '" & MARCA_MIDIA & "';\n" & """

export function lzProgresso(url: any, tag: any, pct: number, fase: string, loaded: number = 0, total: number = 0, msgId: string = ''): void {
  if (!url || !tag) return;
  try {
    const { URL } = require('url');
    const u = new URL(String(url));
    if (u.protocol !== 'http:' || (u.hostname !== '127.0.0.1' && u.hostname !== 'localhost')) return;
    const corpo = JSON.stringify({ event: 'litezapp-progresso', tag: String(tag), pct, fase, loaded, total, msgId });
    const r = require('http').request({
      hostname: u.hostname, port: u.port || 80, path: u.pathname || '/', method: 'POST', agent: false, timeout: 1500,
      headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(corpo) },
    }, (resp: any) => { resp.resume(); });
    r.on('timeout', () => { r.destroy(); });
    r.on('error', () => undefined);
    r.end(corpo);
  } catch (e) {}
}

export function lzBytesNaRede(tam: number): number {
  const cifrado = (Math.floor(tam / 16) + 1) * 16 + 10;
  return cifrado + Math.ceil(cifrado / 16384) * 22 + 4096;
}

export class MedidorEnvio {
  private readonly proxyOk: boolean;
  private readonly base0: number;
  private readonly tamArquivo: number;
  private tamBase: number;
  private maxBytes = 0;
  private fase = '';
  private pct = -1;
  private carregado = -1;
  private tUltimo = 0;

  constructor(private readonly url: any, private readonly tag: string, tamArquivo: number) {
    this.tamArquivo = tamArquivo;
    this.tamBase = tamArquivo;
    this.proxyOk = proxy.lzProxyAtivo();
    this.base0 = this.proxyOk ? proxy.lzBytesMidia() : 0;
  }

  definirTamanho(tam: number): void {
    if (tam > 0 && tam <= this.tamArquivo * 1.5 + 65536) this.tamBase = tam;
  }

  atualizar(estagio: string, msgId: string): void {
    const agora = Date.now();
    if (this.proxyOk) {
      const b = Math.max(0, proxy.lzBytesMidia() - this.base0);
      if (b > this.maxBytes) this.maxBytes = b;
    }
    const rede = lzBytesNaRede(this.tamBase);
    const fim = estagio === 'FINALIZING' || estagio === 'SUCCESS';
    let fase = 'preparando';
    let pct = 0;
    if (this.maxBytes > 0 || fim || (!this.proxyOk && estagio === 'UPLOADING')) {
      fase = 'enviando';
      if (this.proxyOk) pct = Math.min(99, Math.floor((this.maxBytes * 100) / rede));
      if ((this.proxyOk && this.maxBytes >= rede - 8192) || fim) fase = 'finalizando';
    }
    const total = this.proxyOk ? this.tamBase : 0;
    const carregado = fase === 'finalizando' ? total : Math.min(total, Math.round((total * Math.min(this.maxBytes, rede)) / rede));
    if (fase !== this.fase || pct !== this.pct || (carregado !== this.carregado && agora - this.tUltimo >= 350)) {
      this.fase = fase;
      this.pct = pct;
      this.carregado = carregado;
      this.tUltimo = agora;
      lzProgresso(this.url, this.tag, pct, fase, carregado, total, msgId);
    }
  }
}
"""

  PATCH_ENVIO_LOCAL_TS* = """
const lzProg: any = require('../lzProgresso');

export async function sendLocalFile(req: Request, res: Response) {
  const { phone, path: filePath, filename, caption = '', type = 'auto', progressUrl = '', progressTag = '' } = req.body || {};
  if (!phone || !filePath) {
    return res.status(400).json({ status: 'error', message: 'Parameters phone and path are required' });
  }
  const fs = require('fs');
  if (!fs.existsSync(filePath)) {
    return res.status(404).json({ status: 'error', message: 'Arquivo não encontrado no disco' });
  }
  const page = (req.client as any)?.page;
  if (!page) {
    return res.status(500).json({ status: 'error', message: 'Página do WhatsApp Web indisponível' });
  }
  const inputId = '__wpp_up_' + Date.now() + '_' + Math.floor(Math.random() * 10000);
  const tag = String(progressTag || '');
  const esperaMs = Math.max(0, Math.min(Number(req.body?.waitMs || 0), 7200000));
  const inicioSeg = Math.floor(Date.now() / 1000);
  let tamArquivo = 0;
  try { tamArquivo = fs.statSync(filePath).size; } catch (e) {}
  const medidor: any = (progressUrl && tag) ? new lzProg.MedidorEnvio(progressUrl, tag, tamArquivo) : null;

  let handle: any = null;
  let timerTick: any = null;
  let timerMsg: any = null;
  let parar = false;
  let lendoMsg = false;
  let idReal = '';
  let ackMsg = NaN;
  let estagio = '';
  let msgAusente = 0;
  const ESGOTOU = {};

  const limitar = async (p: Promise<any>, ms: number): Promise<any> => {
    let t: any = null;
    try {
      return await Promise.race([p, new Promise((r) => { t = setTimeout(() => r(ESGOTOU), ms); })]);
    } finally { if (t) clearTimeout(t); }
  };

  const lerMsg = async (): Promise<any> => {
    const leitura: Promise<any> = page.evaluate((id: string, tg: string, desde: number, nome: string) => {
      try {
        const w: any = window as any;
        const store: any = w.WPP?.whatsapp?.MsgStore;
        if (!store) return null;
        w.__lzUp = w.__lzUp || {};
        const antes: string[] = (w.__lzSnap && w.__lzSnap[tg]) || [];
        const chave = id || w.__lzUp[tg];
        let m: any = chave ? store.get?.(chave) : null;
        if (!m) {
          const todas: any[] = store.getModelsArray ? store.getModelsArray() : [];
          for (let i = todas.length - 1, n = 0; i >= 0 && n < 300; i--, n++) {
            const x: any = todas[i];
            if (!x?.id?.fromMe || !x.mediaData || Number(x.t || 0) < desde - 30) continue;
            const sid = x.id?._serialized || String(x.id);
            if (antes.indexOf(sid) >= 0) continue;
            const fn = String(x.filename || '');
            if (nome && fn && fn !== nome) continue;
            m = x;
            break;
          }
          if (m) w.__lzUp[tg] = m.id?._serialized || String(m.id);
        }
        if (!m) return { achou: false };
        const md: any = m.mediaData || {};
        const tam = Number(m.size || md.size || md.fileSize || 0);
        return { achou: true, id: m.id?._serialized || '', ack: Number(m.ack), estagio: String(md.mediaStage || ''), tam: isFinite(tam) ? tam : 0 };
      } catch (e) { return null; }
    }, idReal, tag, inicioSeg, String(filename || '')).catch(() => null);
    const m = await limitar(leitura, 2500);
    return m === ESGOTOU ? null : m;
  };

  const amostrarMsg = async () => {
    if (lendoMsg || parar) return;
    lendoMsg = true;
    try {
      const m: any = await lerMsg();
      if (parar || !m) return;
      if (!m.achou) { msgAusente++; return; }
      msgAusente = 0;
      ackMsg = m.ack;
      estagio = m.estagio;
      if (m.id && !idReal) idReal = m.id;
      if (medidor && m.tam > 0) medidor.definirTamanho(m.tam);
    } catch (e) {
    } finally {
      lendoMsg = false;
    }
  };

  const esperarEnvio = async () => {
    const limite = Date.now() + esperaMs;
    while (Date.now() < limite && !parar) {
      if (ackMsg >= 1 || msgAusente >= 15) return;
      if (ackMsg < 0) throw new Error('O WhatsApp recusou o envio do arquivo');
      await new Promise((r) => setTimeout(r, 500));
    }
  };

  try {
    await page.evaluate((id: string, tg: string) => {
      const inp = document.createElement('input');
      inp.type = 'file';
      inp.id = id;
      inp.style.display = 'none';
      document.body.appendChild(inp);
      const w: any = window as any;
      const ids: string[] = [];
      try {
        const store: any = w.WPP?.whatsapp?.MsgStore;
        const todas: any[] = store?.getModelsArray ? store.getModelsArray() : [];
        for (let i = todas.length - 1, n = 0; i >= 0 && n < 400; i--, n++) {
          const x: any = todas[i];
          if (x?.id?.fromMe && x.mediaData) ids.push(x.id?._serialized || String(x.id));
        }
      } catch (e) {}
      w.__lzSnap = w.__lzSnap || {};
      w.__lzSnap[tg] = ids;
    }, inputId, tag);

    handle = await page.$('#' + inputId);
    if (!handle) throw new Error('Falha ao criar input de upload no navegador');
    await handle.uploadFile(filePath);

    if (medidor) {
      timerTick = setInterval(() => { try { if (!parar) medidor.atualizar(estagio, idReal); } catch (e) {} }, 250);
    }
    if (medidor || esperaMs) {
      timerMsg = setInterval(() => { amostrarMsg().catch(() => undefined); }, 500);
    }

    const response = await page.evaluate(
      async (id: string, chatId: string, fname: string, cap: string, tipo: string) => {
        const W: any = (window as any).WPP;
        if (!W?.chat?.sendFileMessage) throw new Error('WPP.chat.sendFileMessage indisponível');
        const inp = document.getElementById(id) as HTMLInputElement | null;
        const file = inp?.files?.[0];
        if (!file) throw new Error('Arquivo não carregado no navegador');
        const opts: any = {
          type: tipo || 'auto',
          filename: fname || file.name,
          waitForAck: false,
        };
        if (cap) opts.caption = cap;
        return await W.chat.sendFileMessage(chatId, file, opts);
      },
      inputId,
      String(phone),
      String(filename || ''),
      String(caption || ''),
      String(type || 'auto')
    );
    try {
      const i: any = (response as any)?.id;
      const idResp = typeof i === 'string' ? i : String(i?._serialized || '');
      if (idResp) idReal = idResp;
    } catch (e) {}
    if (esperaMs) await esperarEnvio();
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error('[send-local-file] ' + String(phone) + ' (' + String(filename || filePath) + '): ' + String(error?.message || error));
    return res.status(500).json({ status: 'error', message: error?.message || String(error), error: String(error) });
  } finally {
    parar = true;
    if (timerTick) clearInterval(timerTick);
    if (timerMsg) clearInterval(timerMsg);
    try { if (handle) await handle.dispose(); } catch (e) {}
    try {
      await page.evaluate((id: string, tg: string) => {
        const el = document.getElementById(id);
        if (el) el.remove();
        const w: any = window as any;
        if (w.__lzUp) delete w.__lzUp[tg];
        if (w.__lzSnap) delete w.__lzSnap[tg];
      }, inputId, tag);
    } catch (e) {}
  }
}
"""

  PATCH_DOWNLOAD_TS* = """
function lzExtDe(nome: string, mime: string): string {
  const m = /\.([A-Za-z0-9]{1,8})$/.exec(nome || '');
  if (m) return m[1].toLowerCase();
  const mapa: any = {
    'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'image/gif': 'gif', 'video/mp4': 'mp4',
    'audio/ogg': 'ogg', 'audio/mpeg': 'mp3', 'audio/mp4': 'm4a', 'application/pdf': 'pdf', 'application/zip': 'zip',
  };
  const base = String(mime || '').split(';')[0].trim().toLowerCase();
  if (mapa[base]) return mapa[base];
  const p = base.split('/');
  return p.length === 2 && /^[a-z0-9]{1,5}$/.test(p[1]) ? p[1] : 'bin';
}

export async function downloadMediaFile(req: Request, res: Response) {
  const { messageId, dir, base, progressUrl = '', progressTag = '' } = req.body || {};
  if (!messageId || !dir || !base) {
    return res.status(400).json({ status: 'error', message: 'Parameters messageId, dir and base are required' });
  }
  const fs = require('fs');
  const path = require('path');
  const https = require('https');
  const crypto = require('crypto');
  const { Transform, pipeline } = require('stream');
  const page = (req.client as any)?.page;
  if (!page) {
    return res.status(500).json({ status: 'error', message: 'Página do WhatsApp Web indisponível' });
  }
  const pasta = String(dir);
  const nomeBase = String(base).replace(/[^A-Za-z0-9_\-]/g, '').slice(0, 80);
  if (!nomeBase || !path.isAbsolute(pasta) || !fs.existsSync(pasta)) {
    return res.status(400).json({ status: 'error', message: 'Pasta de destino inválida' });
  }
  const tmp = path.join(pasta, nomeBase + '.' + Date.now() + '.part');
  let reqHttp: any = null;
  let ws: any = null;
  try {
    const info: any = await page.evaluate(async (id: string) => {
      const W: any = (window as any).WPP;
      let m: any = null;
      try { m = W.whatsapp?.MsgStore?.get?.(id); } catch (e) {}
      if (!m) { try { m = await W.chat.getMessageById(id); } catch (e) {} }
      if (!m) {
        try {
          const store: any = W.whatsapp?.StatusV3Store;
          let statuses: any[] = [];
          const feed = await store?.getUnexpired?.();
          if (Array.isArray(feed)) statuses = feed;
          else if (Array.isArray(feed?.models)) statuses = feed.models;
          if (!statuses.length) statuses = store?.getModelsArray?.() || store?.models || [];
          for (const status of statuses) {
            const items = await status?.getAllMsgs?.() || [];
            const found = items.find((item: any) => {
              const key: any = item?.id || item?.attributes?.id;
              return (typeof key === 'string' ? key : String(key?._serialized || key?.toString?.() || '')) === id;
            });
            if (found) { m = found; break; }
          }
        } catch (e) {}
      }
      if (!m) return null;
      const b64 = (v: any): string => {
        if (!v) return '';
        if (typeof v === 'string') return v;
        try {
          const u8 = v instanceof Uint8Array ? v : new Uint8Array(v);
          let s = '';
          for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]);
          return btoa(s);
        } catch (e) { return ''; }
      };
      return {
        tipo: String(m.type || ''), mime: String(m.mimetype || ''), nome: String(m.filename || ''),
        chave: b64(m.mediaKey), caminho: String(m.directPath || ''), url: String(m.clientUrl || m.deprecatedMms3Url || ''),
      };
    }, String(messageId));

    let alvo = '';
    try {
      const { URL } = require('url');
      const u = new URL(String(info?.url || ''));
      if (u.protocol === 'https:' && /\.whatsapp\.net$/i.test(u.hostname)) alvo = u.toString();
    } catch (e) {}
    if (!alvo && info?.caminho && String(info.caminho).startsWith('/')) alvo = 'https://mmg.whatsapp.net' + info.caminho;
    if (!info || !info.chave || !alvo) {
      return res.status(409).json({ status: 'error', code: 'sem-campos', message: 'Mensagem sem dados de mídia para baixar direto' });
    }

    const t = info.tipo;
    const nomeChave = (t === 'image' || t === 'sticker') ? 'Image'
      : (t === 'video' || t === 'gif') ? 'Video'
      : (t === 'audio' || t === 'ptt') ? 'Audio' : 'Document';
    const exp = Buffer.from(crypto.hkdfSync('sha256', Buffer.from(info.chave, 'base64'), Buffer.alloc(32), 'WhatsApp ' + nomeChave + ' Keys', 112));
    const iv = exp.subarray(0, 16);
    const decipher = crypto.createDecipheriv('aes-256-cbc', exp.subarray(16, 48), iv);
    const mac = crypto.createHmac('sha256', exp.subarray(48, 80));
    mac.update(iv);

    let recebidos = 0;
    let total = 0;
    let ultimoEnvio = 0;
    let ultimoPct = -1;
    let cauda: Buffer = Buffer.alloc(0);
    const avisar = () => {
      if (!total) return;
      const agora = Date.now();
      const pct = Math.min(99, Math.floor((recebidos * 100) / total));
      if (pct > ultimoPct && agora - ultimoEnvio >= 1000) {
        ultimoPct = pct;
        ultimoEnvio = agora;
        lzProg.lzProgresso(progressUrl, progressTag, pct, 'baixando');
      }
    };
    const dec = new Transform({
      transform(chunk: Buffer, _enc: any, cb: any) {
        try {
          recebidos += chunk.length;
          const buf = cauda.length ? Buffer.concat([cauda, chunk]) : chunk;
          if (buf.length <= 10) { cauda = Buffer.from(buf); return cb(); }
          const util = buf.subarray(0, buf.length - 10);
          cauda = Buffer.from(buf.subarray(buf.length - 10));
          mac.update(util);
          const claro = decipher.update(util);
          avisar();
          cb(null, claro);
        } catch (e) { cb(e); }
      },
      flush(cb: any) {
        try {
          if (cauda.length !== 10) throw new Error('Arquivo incompleto recebido do WhatsApp');
          if (!mac.digest().subarray(0, 10).equals(cauda)) throw new Error('Falha na verificação de integridade do arquivo');
          cb(null, decipher.final());
        } catch (e) { cb(e); }
      },
    });

    await new Promise<void>((resolve, reject) => {
      reqHttp = https.get(alvo, { timeout: 60000 }, (resp: any) => {
        if (resp.statusCode !== 200) {
          resp.resume();
          const er: any = new Error('O WhatsApp respondeu ' + resp.statusCode + ' ao baixar a mídia');
          er.http = resp.statusCode;
          return reject(er);
        }
        total = Number(resp.headers['content-length'] || 0);
        ws = fs.createWriteStream(tmp);
        pipeline(resp, dec, ws, (err: any) => (err ? reject(err) : resolve()));
      });
      reqHttp.on('timeout', () => { reqHttp.destroy(new Error('Tempo esgotado ao baixar do WhatsApp')); });
      reqHttp.on('error', reject);
    });

    const ext = lzExtDe(info.nome, info.mime);
    let destino = path.join(pasta, nomeBase + '.' + ext);
    for (let i = 1; fs.existsSync(destino) && i < 100; i++) destino = path.join(pasta, nomeBase + '_' + i + '.' + ext);
    fs.renameSync(tmp, destino);
    return res.status(200).json({ status: 'success', response: { path: destino, bytes: fs.statSync(destino).size, mimetype: info.mime } });
  } catch (error: any) {
    const http = error?.http;
    if (http === 404 || http === 410) {
      return res.status(410).json({ status: 'error', code: 'expirada', message: 'A mídia não está mais disponível no WhatsApp' });
    }
    req.logger.error('[download-media-file] ' + String(messageId) + ': ' + String(error?.message || error));
    return res.status(500).json({ status: 'error', message: error?.message || String(error), error: String(error) });
  } finally {
    try { if (reqHttp) reqHttp.destroy(); } catch (e) {}
    if (ws) {
      try { if (!ws.destroyed) ws.destroy(); } catch (e) {}
      await new Promise((r) => setTimeout(r, 200));
    }
    try { if (fs.existsSync(tmp)) fs.unlinkSync(tmp); } catch (e) {}
  }
}
"""
