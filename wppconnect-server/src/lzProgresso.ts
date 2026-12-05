import * as http from 'http';
import { URL } from 'url';

import * as proxy from './lzProxy';

export const LZ_MIDIA_VER = 'midiaV3';

export function lzProgresso(
  url: any,
  tag: any,
  pct: number,
  fase: string,
  loaded: number = 0,
  total: number = 0,
  msgId: string = ''
): void {
  if (!url || !tag) return;
  try {
    const u = new URL(String(url));
    if (
      u.protocol !== 'http:' ||
      (u.hostname !== '127.0.0.1' && u.hostname !== 'localhost')
    )
      return;
    const corpo = JSON.stringify({
      event: 'litezapp-progresso',
      tag: String(tag),
      pct,
      fase,
      loaded,
      total,
      msgId,
    });
    const r = http.request(
      {
        hostname: u.hostname,
        port: u.port || 80,
        path: u.pathname || '/',
        method: 'POST',
        agent: false,
        timeout: 1500,
        headers: {
          'Content-Type': 'application/json',
          'Content-Length': Buffer.byteLength(corpo),
        },
      },
      (resp: any) => {
        resp.resume();
      }
    );
    r.on('timeout', () => {
      r.destroy();
    });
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

  constructor(
    private readonly url: any,
    private readonly tag: string,
    tamArquivo: number
  ) {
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
    if (
      this.maxBytes > 0 ||
      fim ||
      (!this.proxyOk && estagio === 'UPLOADING')
    ) {
      fase = 'enviando';
      if (this.proxyOk)
        pct = Math.min(99, Math.floor((this.maxBytes * 100) / rede));
      if ((this.proxyOk && this.maxBytes >= rede - 8192) || fim)
        fase = 'finalizando';
    }
    const total = this.proxyOk ? this.tamBase : 0;
    const carregado =
      fase === 'finalizando'
        ? total
        : Math.min(
            total,
            Math.round((total * Math.min(this.maxBytes, rede)) / rede)
          );
    if (
      fase !== this.fase ||
      pct !== this.pct ||
      (carregado !== this.carregado && agora - this.tUltimo >= 350)
    ) {
      this.fase = fase;
      this.pct = pct;
      this.carregado = carregado;
      this.tUltimo = agora;
      lzProgresso(this.url, this.tag, pct, fase, carregado, total, msgId);
    }
  }
}
