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

function aoConectar(
  req: http.IncomingMessage,
  cliente: net.Socket,
  cabeca: Buffer
): void {
  cliente.on('error', () => undefined);
  const m = /^\[?([^\]]+?)\]?:(\d{1,5})$/.exec(String(req.url || ''));
  if (!m) {
    try {
      cliente.end('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n');
    } catch (e) {}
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
      try {
        cliente.end('HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n');
      } catch (e) {}
    }
    encerrar();
  });
  up.on('close', encerrar);
  up.on('end', () => {
    try {
      cliente.end();
    } catch (e) {}
  });
  cliente.on('close', encerrar);
  cliente.on('end', () => {
    try {
      up.end();
    } catch (e) {}
  });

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

export function lzIniciarProxy(
  porta: number = 21471,
  host: string = '127.0.0.1'
): Promise<boolean> {
  if (servidor) return Promise.resolve(escutando);
  return new Promise((resolve) => {
    let resolvido = false;
    const fim = (ok: boolean) => {
      if (!resolvido) {
        resolvido = true;
        resolve(ok);
      }
    };
    try {
      const s = http.createServer((rq, rs) => {
        try {
          rs.writeHead(405, { Connection: 'close' });
          rs.end();
        } catch (e) {}
      });
      s.on('connect', aoConectar);
      s.on('clientError', (_e: any, sock: net.Socket) => {
        try {
          sock.destroy();
        } catch (e) {}
      });
      s.on('error', (e: any) => {
        escutando = false;
        try {
          console.error('[lzProxy] erro: ' + String(e?.message || e));
        } catch (e2) {}
        fim(false);
      });
      s.on('close', () => {
        escutando = false;
      });
      s.listen(porta, host, () => {
        escutando = true;
        fim(true);
      });
      s.keepAliveTimeout = 0;
      servidor = s;
    } catch (e) {
      fim(false);
    }
  });
}

if (process.env.LZ_PROXY === '1') {
  lzIniciarProxy(Number(process.env.LZ_PROXY_PORT || 21471)).catch(
    () => undefined
  );
}
