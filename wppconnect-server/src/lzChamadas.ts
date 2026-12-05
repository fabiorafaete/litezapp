import { Request, Response } from 'express';
import * as path from 'path';

export const LZ_CHAMADAS_VER = 'chamadaV23';

type LzOp = 'state' | 'offer' | 'accept' | 'end' | 'mute';

async function liberarPermissoes(page: any): Promise<void> {
  if (page.__lzPerm) return;
  try {
    const ctx =
      typeof page.browserContext === 'function'
        ? page.browserContext()
        : page.browser().defaultBrowserContext();
    await ctx.overridePermissions('https://web.whatsapp.com', [
      'microphone',
      'camera',
    ]);
    page.__lzPerm = true;
  } catch (e) {}
}

const abrirCdp = async (page: any): Promise<any> =>
  typeof page.createCDPSession === 'function'
    ? await page.createCDPSession()
    : await page.target().createCDPSession();

async function ativarGestoUsuario(page: any): Promise<boolean> {
  try {
    const cdp: any = await abrirCdp(page);
    try {
      await cdp.send('Runtime.evaluate', {
        expression: 'void 0',
        userGesture: true,
      });
      return true;
    } finally {
      try {
        await cdp.detach();
      } catch (e) {}
    }
  } catch (e) {
    return false;
  }
}

const esperaNode = (ms: number) => new Promise((r) => setTimeout(r, ms));

// Com protocolTimeout 0 um page.evaluate preso nunca volta: toda operação tem limite do lado do Node.
const comLimite = <T>(p: Promise<T>, ms: number, nome: string): Promise<T> =>
  Promise.race([
    p,
    new Promise<T>((_, rej) =>
      setTimeout(() => rej(new Error(nome + ' excedeu ' + ms + ' ms')), ms)
    ),
  ]);
const LIMITE_OP: any = {
  state: 4000,
  mute: 6000,
  end: 8000,
  accept: 15000,
  offer: 40000,
};

// Mantém foco emulado na aba para a pilha VoIP não entrar em espera em segundo plano.
async function manterFoco(page: any): Promise<void> {
  if (page.__lzFoco) return;
  try {
    const cdp: any = await abrirCdp(page);
    await cdp.send('Emulation.setFocusEmulationEnabled', { enabled: true });
    if (typeof cdp.once === 'function') {
      cdp.once('disconnected', () => {
        if (page.__lzFoco === cdp) page.__lzFoco = null;
      });
    }
    page.__lzFoco = cdp;
  } catch (e) {}
}

// Diálogos abertos, foco e captura de tela (lz-chamada-falha.png) para diagnosticar a falha.
async function diagnosticoTela(page: any): Promise<string> {
  const partes: string[] = [];
  try {
    const info: any = await Promise.race([
      page.evaluate(() => {
        const doc: any = document as any;
        const ds: any[] = Array.from(
          doc.querySelectorAll(
            '[role="dialog"], [data-animate-modal-popup="true"], [role="alertdialog"]'
          )
        );
        const textos: string[] = [];
        for (const d of ds) {
          const t = String(d.innerText || '')
            .replace(/\s+/g, ' ')
            .trim();
          if (t) textos.push(t.slice(0, 140));
          if (textos.length >= 2) break;
        }
        return {
          dialogos: textos,
          foco: doc.hasFocus ? !!doc.hasFocus() : null,
        };
      }),
      esperaNode(2500).then(() => null),
    ]);
    if (info) {
      partes.push(
        'dialogos [' + (info.dialogos.join(' || ') || 'nenhum') + ']'
      );
      partes.push(
        'aba com foco ' +
          (info.foco === null ? 'n/d' : info.foco ? 'sim' : 'não')
      );
    } else partes.push('aba não respondeu ao diagnóstico');
  } catch (e) {}
  try {
    const caminho: string = path.join(process.cwd(), 'lz-chamada-falha.png');
    await Promise.race([page.screenshot({ path: caminho }), esperaNode(4000)]);
    partes.push('captura ' + caminho);
  } catch (e) {}
  return partes.join(', ');
}

// Acha os diálogos que travam a chamada: confirmação, apresentação das ligações na web e "Novidades".
async function acharDialogoChamada(page: any): Promise<any> {
  return await page.evaluate(() => {
    const doc: any = document as any;
    const dialogos: any[] = Array.from(
      doc.querySelectorAll(
        '[role="dialog"], [data-animate-modal-popup="true"], [data-animate-modal-body="true"]'
      )
    );
    const reTexto =
      /(iniciar|fazer|start|make|place|pode)[^.?]{0,60}(chamada|call|liga[cç][aãoõ]+)|(chamada|liga[cç][aã]o) (de voz|de v[ií]deo)|(voice|video) call|novidades do whatsapp|what.?s new/i;
    const reCancelar = /cancel|agora n[aã]o|n[aã]o|not now|dismiss|^no$/i;
    const reEvitar =
      /saiba mais|learn more|configura|personaliz|settings|termos|pol[ií]tica|privacy/i; // nunca clicar: abrem páginas/abas
    const rePreferido =
      /^(ok|entendi|continuar|continue|got it|ligar|chamar|iniciar|start|call|fechar|close)\b/i;
    const centro = (el: any) => {
      const r = el.getBoundingClientRect();
      return {
        x: Math.round(r.left + r.width / 2),
        y: Math.round(r.top + r.height / 2),
        w: r.width,
        h: r.height,
      };
    };
    for (const d of dialogos) {
      const rd = d.getBoundingClientRect ? d.getBoundingClientRect() : null;
      if (!rd || rd.width < 10 || rd.height < 10) continue;
      const txt = String(d.innerText || '')
        .replace(/\s+/g, ' ')
        .trim();
      if (!reTexto.test(txt)) continue;
      const botoes: any[] = Array.from(
        d.querySelectorAll('button, [role="button"]')
      );
      let confirmar: any = null;
      let cancelar: any = null;
      for (const b of botoes) {
        const c = centro(b);
        if (c.w < 6 || c.h < 6) continue;
        const rotulo = String(
          (b.innerText || '') + ' ' + (b.getAttribute('aria-label') || '')
        )
          .replace(/\s+/g, ' ')
          .trim();
        if (!rotulo) continue;
        if (reEvitar.test(rotulo)) continue;
        if (reCancelar.test(rotulo)) {
          if (!cancelar) cancelar = c;
        } else if (rePreferido.test(rotulo)) {
          confirmar = c;
          break;
        } else confirmar = c; // sem rótulo conhecido: o último botão que não é "cancelar"
      }
      return { achou: true, texto: txt.slice(0, 120), confirmar, cancelar };
    }
    return { achou: false };
  });
}

// Roda em paralelo ao offer: se o WhatsApp Web pedir confirmação da chamada, clica em "confirmar" (clique real).
function vigiarConsentimento(page: any) {
  let ativo = true;
  let clicou = false;
  const laco = (async () => {
    while (ativo) {
      try {
        const d: any = await acharDialogoChamada(page);
        if (ativo && d && d.achou) {
          if (d.confirmar) await page.mouse.click(d.confirmar.x, d.confirmar.y);
          else await page.keyboard.press('Escape'); // aviso sem botão claro (ex.: Novidades): fecha com Esc
          clicou = true;
          await esperaNode(900);
          continue;
        }
      } catch (e) {}
      await esperaNode(300);
    }
  })();
  return {
    parar: async (cancelarSeAberto: boolean): Promise<boolean> => {
      ativo = false;
      try {
        await laco;
      } catch (e) {}
      if (cancelarSeAberto) {
        try {
          const d: any = await acharDialogoChamada(page);
          if (d && d.achou) {
            if (d.cancelar) await page.mouse.click(d.cancelar.x, d.cancelar.y);
            else await page.keyboard.press('Escape');
          }
        } catch (e) {}
      }
      return clicou;
    },
  };
}

export async function lzChamada(req: Request, res: Response, op: LzOp) {
  try {
    const page = (req.client as any)?.page;
    if (!page) {
      return res.status(200).json({
        status: 'success',
        response: { ok: false, codigo: 'SEM_PAGINA' },
      });
    }
    const corpo: any = req.body || {};
    if (op === 'offer' || op === 'accept') {
      await liberarPermissoes(page);
      corpo.__gesto = await ativarGestoUsuario(page);
    }
    const rodar = (o: string): Promise<any> =>
      comLimite(
        page.evaluate(
          async (operacao: string, a: any) => {
            const w: any = window as any;
            const W: any = w.WPP;

            // Aviso único do WhatsApp Web ("As ligações de voz e vídeo já estão disponíveis" / "Novidades"): fica por cima da
            // conversa e prende o foco. Fechado aqui, na própria página, assim que aparece (antes de qualquer checagem do VoIP).
            if (!w.__lzAviso) {
              w.__lzAviso = true;
              const reAviso =
                /liga[cç][õo]es.{0,40}dispon[ií]ve|calls.{0,40}available|novidades do whatsapp|what.?s new/i;
              const reOk =
                /^(ok|entendi|continuar|continue|got it|fechar|close|agora n[aã]o|not now)$/i;
              const reEvitar = /saiba mais|learn more|configura|settings/i;
              const fecharAviso = () => {
                try {
                  const ds: any[] = Array.from(
                    document.querySelectorAll(
                      '[role="dialog"], [data-animate-modal-popup="true"]'
                    )
                  );
                  for (const d of ds) {
                    if (
                      !reAviso.test(
                        String(d.innerText || '').replace(/\s+/g, ' ')
                      )
                    )
                      continue;
                    const bs: any[] = Array.from(
                      d.querySelectorAll('button, [role="button"]')
                    );
                    const rot = (b: any): string =>
                      String(
                        (b.innerText || '') +
                          ' ' +
                          (b.getAttribute('aria-label') || '')
                      )
                        .replace(/\s+/g, ' ')
                        .trim();
                    let alvo: any = bs.find((b: any) => reOk.test(rot(b)));
                    if (!alvo)
                      alvo = bs
                        .reverse()
                        .find((b: any) => rot(b) && !reEvitar.test(rot(b)));
                    if (alvo) alvo.click();
                  }
                } catch (e) {}
              };
              setInterval(fecharAviso, 800);
              fecharAviso();
            }
            if (!W || !W.call)
              return {
                ok: false,
                codigo: 'SEM_VOIP',
                detalhe: 'WPP.call indisponível',
              };
            if (typeof W.call.getActiveCall !== 'function') {
              return {
                ok: false,
                codigo: 'SEM_VOIP',
                detalhe:
                  'o wa-js ' +
                  String(W.version || '?') +
                  ' do servidor não tem WPP.call.getActiveCall (a pilha de voz nativa); instale o wa-js 4.8.4 ou mais novo',
              };
            }

            const sid = (x: any): string => {
              try {
                if (!x) return '';
                if (typeof x === 'string') return x;
                return (
                  x._serialized ||
                  (x.user && x.server ? x.user + '@' + x.server : '') ||
                  ''
                );
              } catch (e) {
                return '';
              }
            };
            const codigoDe = (e: any): string => {
              try {
                return String((e && e.code) || '');
              } catch (x) {
                return '';
              }
            };
            const curto = (e: any): string => {
              try {
                const cod = codigoDe(e);
                const msg =
                  (e && e.message) ||
                  (typeof e === 'string' ? e : '') ||
                  (e && e.name) ||
                  'erro desconhecido';
                return ((cod ? '[' + cod + '] ' : '') + String(msg))
                  .split('\n')[0]
                  .slice(0, 200);
              } catch (x) {
                return 'erro desconhecido';
              }
            };
            const espera = (ms: number) =>
              new Promise((r) => setTimeout(r, ms));

            // Estado numérico (CALL_STATES): 1 Calling, 2 PreacceptReceived, 3 ReceivedCall, 4 AcceptSent, 5 AcceptReceived,
            // 6 CallActive, 8 ReceivedCallWithoutOffer, 9 Rejoining, 11 ConnectedLonely, 12 PreCalling, 14 CallBCallStarting.
            // Versões antigas devolvem texto; -1 = encerrada.
            const TEXTO_ESTADO: any = {
              OUTGOING_CALLING: 1,
              OUTGOING_RING: 2,
              INCOMING_RING: 3,
              CONNECTING: 5,
              ACTIVE: 6,
              CONNECTION_LOST: 6,
            };
            const TEXTO_FIM: any = {
              ENDED: 1,
              REJECTED: 1,
              FAILED: 1,
              NOT_ANSWERED: 1,
              HANDLED_REMOTELY: 1,
              REMOTE_CALL_IN_PROGRESS: 1,
            };
            const estadoDe = (c: any): number => {
              try {
                const s: any = c.getState ? c.getState() : c.state;
                if (typeof s === 'number') return s;
                if (typeof s === 'string')
                  return TEXTO_FIM[s] ? -1 : TEXTO_ESTADO[s] || 0;
              } catch (e) {}
              return 0;
            };
            const ativa = (): any => {
              try {
                return W.call.getActiveCall() || undefined;
              } catch (e) {
                return undefined;
              }
            };

            // Eventos de ligação (motivo do fim, microfone), registrados uma vez por página.
            if (!w.__lzCall) {
              const novo: any = {
                ultima: null,
                mudo: false,
                tocando: {},
                mudoAplicado: {},
                geracao: 0,
              };
              w.__lzCall = novo;
              try {
                W.on('call.ringing', (c: any) => {
                  novo.tocando[String(c && c.id)] = true;
                });
              } catch (e) {}
              try {
                W.on('call.mute_state', (c: any) => {
                  if (
                    c &&
                    c.isSelf !== false &&
                    typeof c.selfMuted === 'boolean'
                  )
                    novo.mudo = c.selfMuted;
                });
              } catch (e) {}
              try {
                W.on('call.ended', (c: any) => {
                  novo.ultima = {
                    id: String(c && c.id),
                    resultado: String((c && c.resultName) || ''),
                    porMim: !!(c && c.endedByMe),
                    ativaMs: Number((c && c.activeDuration) || 0),
                    conectou: !!(c && c.wasConnected),
                    em: Date.now(),
                  };
                  delete novo.tocando[String(c && c.id)];
                  novo.mudo = false;
                  novo.mudoAplicado = {};
                  try {
                    if (w.__lzMic) {
                      w.__lzMic.trilhas = [];
                    }
                  } catch (e) {}
                });
              } catch (e) {}
            }
            const est: any = w.__lzCall;

            // O wa-js só avisa a falha do init do VoIP via console.warn: guarda os avisos para o diagnóstico.
            if (!w.__lzLogs) {
              const logs: string[] = [];
              w.__lzLogs = logs;
              for (const nivel of ['warn', 'error']) {
                try {
                  const orig: any = (console as any)[nivel];
                  (console as any)[nivel] = function (...args: any[]) {
                    try {
                      const txt = args
                        .map((x: any) =>
                          x && x.message ? String(x.message) : String(x)
                        )
                        .join(' ')
                        .slice(0, 240);
                      if (/WA-JS|voip|call|stack/i.test(txt)) {
                        logs.push(nivel + ': ' + txt);
                        if (logs.length > 8) logs.shift();
                      }
                    } catch (e) {}
                    return orig.apply(console, args);
                  };
                } catch (e) {}
              }
            }

            // O getUserMedia da página pede o dispositivo padrão, 48 kHz, e guarda as trilhas (o mudo funciona antes de conectar).
            const instalarMic = (cfg: any) => {
              const md: any = (navigator as any).mediaDevices;
              if (!md || typeof md.getUserMedia !== 'function') return;
              if (!w.__lzMic) {
                const mic: any = {
                  cfg: {},
                  trilhas: [],
                  orig: md.getUserMedia.bind(md),
                };
                w.__lzMic = mic;
                md.getUserMedia = async function (c: any) {
                  let pedido: any = c;
                  try {
                    if (c && c.audio) {
                      const k: any = mic.cfg || {};
                      const base: any =
                        typeof c.audio === 'object' ? c.audio : {};
                      const novo: any = Object.assign({}, base);
                      if (!base.deviceId && k.dispositivo)
                        novo.deviceId = { ideal: String(k.dispositivo) };
                      if (k.canais)
                        novo.channelCount = { ideal: Number(k.canais) };
                      if (k.taxa) novo.sampleRate = { ideal: Number(k.taxa) };
                      if (typeof k.eco === 'boolean')
                        novo.echoCancellation = k.eco;
                      if (typeof k.ruido === 'boolean')
                        novo.noiseSuppression = k.ruido;
                      if (typeof k.ganho === 'boolean')
                        novo.autoGainControl = k.ganho;
                      pedido = Object.assign({}, c, { audio: novo });
                    }
                  } catch (e) {
                    pedido = c;
                  }
                  let stream: any;
                  try {
                    stream = await mic.orig(pedido);
                  } catch (e) {
                    if (pedido !== c) stream = await mic.orig(c);
                    else throw e;
                  }
                  try {
                    mic.trilhas = mic.trilhas.filter(
                      (t: any) => t && t.readyState === 'live'
                    );
                    for (const t of stream.getAudioTracks())
                      mic.trilhas.push(t);
                    if (est.mudo)
                      for (const t of mic.trilhas) t.enabled = false;
                  } catch (e) {}
                  return stream;
                };
              }
              w.__lzMic.cfg = cfg || {};
            };
            if (
              (operacao === 'offer' || operacao === 'accept') &&
              a &&
              a.ajustarMic
            ) {
              try {
                instalarMic(a.audio);
              } catch (e) {}
            }

            const versao = String(
              W.version || (W.constants && W.constants.VERSION) || '?'
            );
            const validarBasico = (alvo: string): any => {
              if (
                !alvo ||
                /@(broadcast|newsletter)$/.test(alvo) ||
                alvo.indexOf('status@') === 0
              )
                return { ok: false, codigo: 'ALVO_INVALIDO' };
              if (ativa()) return { ok: false, codigo: 'JA_EM_CHAMADA' };
              return null;
            };

            if (operacao === 'state') {
              const c: any = ativa();
              if (!c) return { ativa: false, ultima: est.ultima };
              const cid = String(c.id);
              const st = estadoDe(c);
              const conectada = st === 6 || st === 11;
              const entrada = c.outgoing !== true;
              const grupoId = sid(c.groupJid);
              // Mudo pedido antes de conectar: aplicado quando a ligação conecta.
              if (
                conectada &&
                !!est.mudoAplicado[cid] !== !!est.mudo &&
                typeof W.call.setMute === 'function'
              ) {
                try {
                  const r: any = await W.call.setMute(!!est.mudo, cid);
                  if (r !== false) est.mudoAplicado[cid] = !!est.mudo;
                } catch (e) {
                  est.mudoAplicado[cid] = !!est.mudo;
                }
              }
              return {
                ativa: true,
                id: cid,
                estado: st,
                entrada,
                video: !!c.isVideo,
                grupo: !!c.isGroup || !!grupoId,
                tocando: !entrada && (st === 2 || !!est.tocando[cid]),
                aceita: conectada || st === 4 || st === 5,
                conectada,
                mudo: !!est.mudo,
                peer: sid(c.peerJid),
                grupoId,
                ultima: est.ultima,
              };
            }

            if (operacao === 'offer') {
              const alvo = String(a.phone || '');
              const video = !!a.isVideo;
              const invalido = validarBasico(alvo);
              if (invalido) return invalido;
              const grupo = /@g\.us$/.test(alvo);
              const fns: any = W.whatsapp && W.whatsapp.functions;
              const origStart: any =
                fns && typeof fns.startWAWebVoipCall === 'function'
                  ? fns.startWAWebVoipCall
                  : null;
              if (
                grupo
                  ? typeof W.call.offerGroup !== 'function'
                  : !origStart && typeof W.call.offer !== 'function'
              ) {
                return {
                  ok: false,
                  codigo: 'SEM_VOIP',
                  detalhe: grupo
                    ? 'WPP.call.offerGroup indisponível'
                    : 'WPP.call.offer e startWAWebVoipCall indisponíveis',
                };
              }
              let proprio = false;
              const candidatos: string[] = [alvo];
              if (grupo) {
                let membro = true;
                try {
                  membro = await W.group.iAmMember(alvo);
                } catch (e) {}
                if (!membro) return { ok: false, codigo: 'NAO_MEMBRO' };
                let n = 0;
                try {
                  const ps: any = await W.group.getParticipants(alvo);
                  n = Array.isArray(ps)
                    ? ps.length
                    : Number((ps && ps.length) || 0);
                } catch (e) {}
                if (n > 0 && n <= 1)
                  return {
                    ok: false,
                    codigo: 'GRUPO_SEM_OUTROS',
                    participantes: n,
                  };
                if (n > Number(a.maxParticipantes || 32))
                  return {
                    ok: false,
                    codigo: 'GRUPO_GRANDE',
                    participantes: n,
                  };
                try {
                  const chat: any = await W.chat.get(alvo);
                  const gm: any = chat && chat.groupMetadata;
                  if (gm) {
                    if (
                      gm.isParentGroup === true ||
                      gm.defaultSubgroup === true
                    )
                      return { ok: false, codigo: 'GRUPO_COMUNIDADE' };
                    if (gm.suspended === true || gm.terminated === true)
                      return { ok: false, codigo: 'GRUPO_SUSPENSO' };
                    if (a.bloquearSoAdmin && gm.announce) {
                      let adm = false;
                      try {
                        adm = await W.group.iAmAdmin(alvo);
                      } catch (e) {}
                      if (!adm) return { ok: false, codigo: 'GRUPO_SO_ADMIN' };
                    }
                  }
                } catch (e) {}
              } else {
                let bloqueado = false;
                try {
                  bloqueado = !!W.blocklist.isBlocked(alvo);
                } catch (e) {}
                if (bloqueado) return { ok: false, codigo: 'BLOQUEADO' };
                const meus: string[] = [];
                try {
                  meus.push(sid(W.conn.getMyUserId()));
                } catch (e) {}
                try {
                  meus.push(sid(W.conn.getMyUserLid()));
                } catch (e) {}
                proprio = meus.indexOf(alvo) >= 0;
                if (proprio && !a.permitirProprio)
                  return { ok: false, codigo: 'PROPRIO_NUMERO' };
                // Par @c.us <-> @lid: o outro formato é tentado se o VoIP recusar o primeiro.
                try {
                  const entry: any = await Promise.race([
                    W.contact?.getPnLidEntry?.(alvo),
                    espera(1500),
                  ]);
                  if (entry) {
                    for (const x of [sid(entry.lid), sid(entry.phoneNumber)]) {
                      if (x && candidatos.indexOf(x) < 0) candidatos.push(x);
                    }
                  }
                } catch (e) {}
              }

              try {
                if (W.chat && typeof W.chat.find === 'function') {
                  await Promise.race([W.chat.find(alvo), espera(2000)]);
                }
              } catch (e) {}

              // Sonda do microfone: se o getUserMedia trava ou é negado, a pilha de voz nunca inicia.
              const sonda: string = await Promise.race([
                (async () => {
                  try {
                    const st: any = await (
                      navigator as any
                    ).mediaDevices.getUserMedia({ audio: true });
                    st.getTracks().forEach((t: any) => t.stop());
                    if (w.__lzMic)
                      w.__lzMic.trilhas = w.__lzMic.trilhas.filter(
                        (t: any) => t && t.readyState === 'live'
                      );
                    return '';
                  } catch (e: any) {
                    return (
                      String((e && e.name) || 'Erro') +
                      ': ' +
                      String((e && e.message) || '')
                    );
                  }
                })(),
                espera(4000).then(() => 'TRAVOU'),
              ]);
              if (sonda === 'TRAVOU') {
                return {
                  ok: false,
                  codigo: 'FALHOU',
                  detalhe:
                    'o Chrome do servidor não respondeu ao pedido de microfone (permissão pendente)',
                };
              }
              if (sonda) return { ok: false, codigo: 'FALHOU', detalhe: sonda };
              // Refaz o init do VoIP (uma vez por página) capturando o motivo, pois o wa-js engole a falha.
              let ifaceErro = '';
              let voipInit = '';
              let stackDiag = '';
              if (
                a.usarInterface &&
                !w.__lzIface &&
                typeof W.call.enableCallInterface === 'function'
              ) {
                const marca = (w.__lzLogs || []).length;
                try {
                  await Promise.race([
                    W.call.enableCallInterface(),
                    espera(8000),
                  ]);
                  w.__lzIface = true;
                } catch (e) {
                  ifaceErro = curto(e);
                }
                try {
                  const novos: string[] = (w.__lzLogs || []).slice(
                    Math.max(0, marca)
                  );
                  if (
                    novos.some((x: string) =>
                      /inicializar manualmente o VoIP/i.test(x)
                    )
                  ) {
                    voipInit = novos.filter((x: string) =>
                      /inicializar manualmente o VoIP/i.test(x)
                    )[0];
                    const rb: any =
                      W.whatsapp && (W.whatsapp as any).requireVoipJsBackend;
                    if (typeof rb === 'function') {
                      const be: any = await Promise.race([
                        rb(),
                        espera(6000).then(() => 'TRAVOU'),
                      ]);
                      if (be === 'TRAVOU')
                        voipInit += ' | requireVoipJsBackend travou';
                      else if (
                        !be ||
                        !be.WAWebVoipInit ||
                        typeof be.WAWebVoipInit.initWAWebVoip !== 'function'
                      )
                        voipInit += ' | WAWebVoipInit ausente';
                      else {
                        await Promise.race([
                          be.WAWebVoipInit.initWAWebVoip(),
                          espera(8000),
                        ]);
                        voipInit += ' | init refeito';
                      }
                    } else voipInit += ' | requireVoipJsBackend ausente';
                  }
                } catch (e) {
                  voipInit =
                    (voipInit ? voipInit + ' | ' : '') + 'init: ' + curto(e);
                }
              }
              // A pilha VoIP precisa resolver antes do offer.
              try {
                const gv: any =
                  W.whatsapp &&
                  W.whatsapp.functions &&
                  (W.whatsapp.functions as any).getVoipStackInterface;
                if (typeof gv === 'function') {
                  const pilha: any = await Promise.race([
                    gv(),
                    espera(5000).then(() => 'TRAVOU'),
                  ]);
                  stackDiag =
                    pilha === 'TRAVOU'
                      ? 'pilha VoIP travou'
                      : pilha
                      ? 'pilha VoIP ok'
                      : 'pilha VoIP nula';
                } else stackDiag = 'getVoipStackInterface ausente';
              } catch (e) {
                stackDiag = 'pilha VoIP: ' + curto(e);
              }

              let viaDireta = false;
              // 1:1: mesma chamada dos botões nativos (8 = CALL_FROM_UI, 5 = LOBBY_ENTRY_POINT; entryTrust 'user_gesture' evita o diálogo de confirmação).
              const iniciar = async (alvoAtual: string): Promise<any> => {
                if (grupo)
                  return await W.call.offerGroup(alvoAtual, { isVideo: video });
                if (origStart) {
                  viaDireta = true;
                  const wid: any = W.whatsapp.WidFactory.createWid(alvoAtual);
                  return await origStart.call(fns, wid, video, 8, 5, null, {
                    entryTrust: 'user_gesture',
                  });
                }
                return await W.call.offer(alvoAtual, { isVideo: video });
              };

              est.ultima = null;
              est.mudo = false;
              est.mudoAplicado = {};
              const minha = ++est.geracao;
              let falha: any = null;
              let retorno: any;
              let terminou = false;
              let c: any;
              const alvosTentados: string[] = [];

              const limiteTotal =
                Date.now() +
                Math.max(3000, Math.min(Number(a.esperaMs || 9000), 20000));
              for (let idx = 0; idx < candidatos.length; idx++) {
                const alvoAtual = candidatos[idx];
                alvosTentados.push(alvoAtual);
                falha = null;
                retorno = undefined;
                terminou = false;
                const disparo = (async () => {
                  try {
                    retorno = await iniciar(alvoAtual);
                  } catch (e) {
                    falha = e;
                  }
                  terminou = true;
                })();

                const fatia =
                  idx < candidatos.length - 1
                    ? Math.min(limiteTotal, Date.now() + 5500)
                    : limiteTotal;
                while (Date.now() < fatia) {
                  c = ativa();
                  if (c || falha || terminou) break;
                  await espera(120);
                }
                if (!c && !falha && !terminou) {
                  await Promise.race([disparo, espera(600)]);
                  c = ativa();
                }
                if (!c && retorno && retorno.id && estadoDe(retorno) !== -1)
                  c = retorno;
                if (c || falha) break;
                // Se o offer anterior ainda não terminou, não dispara outro candidato (evita call_start_in_progress).
                if (!terminou) {
                  disparo.then(async () => {
                    try {
                      const x: any = ativa();
                      if (est.geracao === minha && x && x.outgoing === true)
                        await W.call.end(String(x.id));
                    } catch (e) {}
                  });
                  break;
                }
              }

              if (c) {
                if (c.outgoing === false)
                  return { ok: false, codigo: 'JA_EM_CHAMADA' };
                return { ok: true, id: String(c.id), estado: estadoDe(c) };
              }
              if (falha) {
                const msg = curto(falha);
                if (codigoDe(falha) === 'call_start_in_progress') {
                  try {
                    await W.call.end();
                  } catch (e) {} // tenta soltar a tentativa presa; na próxima ligação costuma liberar
                  return {
                    ok: false,
                    codigo: 'NAO_INICIOU',
                    detalhe:
                      'uma tentativa anterior ficou presa no WhatsApp Web; feche e abra o LiteZapp para reiniciar o servidor do WhatsApp',
                  };
                }
                if (/voip|stack/i.test(msg))
                  return { ok: false, codigo: 'SEM_VOIP', detalhe: msg };
                if (proprio)
                  return { ok: false, codigo: 'PROPRIO_NUMERO', detalhe: msg };
                return { ok: false, codigo: 'FALHOU', detalhe: msg };
              }
              const diag: string[] = [];
              try {
                diag.push(
                  'pilha ' +
                    (W.whatsapp && W.whatsapp.functions
                      ? typeof W.whatsapp.functions.startWAWebVoipCall
                      : 'n/d')
                );
              } catch (e) {}
              try {
                const m: any = await (navigator as any).permissions.query({
                  name: 'microphone',
                });
                diag.push('microfone ' + m.state);
              } catch (e) {}
              try {
                const d: any[] = await (
                  navigator as any
                ).mediaDevices.enumerateDevices();
                diag.push(
                  'entradas de áudio ' +
                    d.filter((x: any) => x.kind === 'audioinput').length
                );
              } catch (e) {}
              try {
                diag.push('vis ' + String(document.visibilityState));
              } catch (e) {}
              try {
                const ua: any = (navigator as any).userActivation;
                diag.push(
                  'gesto ' +
                    (a && a.__gesto ? 'cdp' : 'não') +
                    '/' +
                    (ua ? (ua.isActive ? 'ativo' : 'inativo') : 'n/d')
                );
              } catch (e) {}
              try {
                diag.push(
                  'WhatsApp Web ' + String((w.Debug && w.Debug.VERSION) || '?')
                );
              } catch (e) {}
              try {
                const mj = (navigator.userAgent.match(/Chrome\/(\d+)/) ||
                  [])[1];
                if (mj && Number(mj) < 120)
                  diag.push(
                    'ATENÇÃO: user agent de Chrome ' +
                      mj +
                      ' (antigo); o WhatsApp Web desativa ligações assim. Reinicie o LiteZapp para o ajuste do user agent valer'
                  );
              } catch (e) {}
              try {
                const uad: any = (navigator as any).userAgentData;
                diag.push(
                  'userAgentData ' +
                    (uad
                      ? 'marcas [' +
                        (uad.brands || [])
                          .map((b: any) => b.brand + ' ' + b.version)
                          .join(', ') +
                        ']'
                      : 'ausente')
                );
              } catch (e) {}
              try {
                diag.push(
                  'UA ' +
                    navigator.userAgent
                      .replace(/^Mozilla\/5\.0 /, '')
                      .slice(0, 110) +
                    ', webdriver ' +
                    String((navigator as any).webdriver) +
                    ', isolado ' +
                    String((w as any).crossOriginIsolated)
                );
              } catch (e) {}
              try {
                diag.push('alvos: ' + alvosTentados.join(' -> '));
              } catch (e) {}
              diag.push(
                'inicio ' +
                  (grupo
                    ? 'offerGroup'
                    : viaDireta
                    ? 'startWAWebVoipCall direto'
                    : 'offer do wa-js')
              );
              if (ifaceErro) diag.push('enableCallInterface: ' + ifaceErro);
              if (voipInit) diag.push('init VoIP: ' + voipInit);
              if (stackDiag) diag.push(stackDiag);
              try {
                const l: string[] = (w.__lzLogs || []).slice(-3);
                if (l.length) diag.push('console: ' + l.join(' | '));
              } catch (e) {}
              if (terminou && retorno === undefined)
                diag.push(
                  'offer terminou sem erro e sem criar chamada de saída no CallStore (startWAWebVoipCall não gerou a chamada)'
                );
              return {
                ok: false,
                codigo: 'NAO_INICIOU',
                detalhe:
                  (terminou
                    ? 'o WhatsApp Web não registrou a chamada'
                    : 'a pilha de voz do WhatsApp Web não respondeu') +
                  ' (wa-js ' +
                  versao +
                  ', retorno do offer ' +
                  (retorno === undefined ? 'vazio' : typeof retorno) +
                  '; ' +
                  diag.join(', ') +
                  ')',
              };
            }

            if (operacao === 'accept') {
              const c0: any = ativa();
              if (!c0 || c0.outgoing === true)
                return {
                  ok: false,
                  codigo: 'SEM_CHAMADA',
                  detalhe: 'a ligação não está mais tocando',
                };
              const cid = String(c0.id);
              const tentativas: any[] = a.video
                ? [
                    { audio: true, video: true },
                    { audio: true, video: false },
                  ]
                : [{ audio: true, video: false }];
              let erro = '';
              est.mudo = false;
              est.mudoAplicado = {};
              for (const opcoes of tentativas) {
                try {
                  const r: any = await W.call.accept(cid, opcoes);
                  if (r !== false)
                    return { ok: true, comVideo: !!opcoes.video };
                  erro = 'accept retornou false';
                } catch (e) {
                  if (codigoDe(e) === 'call_not_found')
                    return {
                      ok: false,
                      codigo: 'SEM_CHAMADA',
                      detalhe: curto(e),
                    };
                  erro = curto(e);
                }
                if (!ativa())
                  return { ok: false, codigo: 'SEM_CHAMADA', detalhe: erro };
              }
              return { ok: false, codigo: 'FALHOU', detalhe: erro };
            }

            if (operacao === 'end') {
              // Cancela, recusa ou encerra conforme o estado, com o id da chamada ativa.
              const c: any = ativa();
              const cid = c ? String(c.id) : '';
              const st = c ? estadoDe(c) : 0;
              const entrada = !!c && c.outgoing !== true;
              const recusar =
                entrada && st !== 4 && st !== 5 && st !== 6 && st !== 11;
              const passos: Array<() => Promise<any>> = recusar
                ? [() => W.call.reject(cid || undefined), () => W.call.end()]
                : [() => W.call.end(cid || undefined), () => W.call.end()];
              if (!recusar && a.recusar && typeof W.call.reject === 'function')
                passos.push(() => W.call.reject());
              let erro = '';
              let naoEncontrada = false;
              for (const passo of passos) {
                try {
                  const r: any = await passo();
                  if (r !== false) return { ok: true };
                  erro = 'o WhatsApp não encerrou a ligação';
                } catch (e) {
                  if (codigoDe(e) === 'call_not_found') naoEncontrada = true;
                  else erro = curto(e);
                }
                if (!ativa()) return { ok: true, jaEncerrada: true };
              }
              if (naoEncontrada && !erro)
                return { ok: true, jaEncerrada: true };
              return {
                ok: false,
                codigo: 'FALHOU',
                detalhe: erro || 'o WhatsApp não encerrou a ligação',
              };
            }

            if (operacao === 'mute') {
              const mudo = !!a.mudo;
              const c: any = ativa();
              if (!c)
                return {
                  ok: false,
                  codigo: 'SEM_CHAMADA',
                  detalhe: 'não há ligação em andamento',
                };
              est.mudo = mudo;
              let viaTrilha = false;
              try {
                const mic: any = w.__lzMic;
                if (mic) {
                  mic.trilhas = mic.trilhas.filter(
                    (t: any) => t && t.readyState === 'live'
                  );
                  for (const t of mic.trilhas) t.enabled = !mudo;
                  viaTrilha = mic.trilhas.length > 0;
                }
              } catch (e) {}
              const st = estadoDe(c);
              const conectada = st === 6 || st === 11;
              let viaApi = false;
              let erroApi = '';
              // Antes de conectar a API pode recusar: vale a trilha ou o mudo pendente.
              if (typeof W.call.setMute === 'function') {
                try {
                  const r: any = await W.call.setMute(mudo, String(c.id));
                  viaApi = r !== false;
                  if (viaApi) est.mudoAplicado[String(c.id)] = mudo;
                } catch (e) {
                  erroApi = curto(e);
                }
              }
              if (viaApi || viaTrilha) return { ok: true, mudo };
              if (!conectada) return { ok: true, mudo, pendente: true };
              return {
                ok: false,
                codigo: 'FALHOU',
                detalhe: erroApi || 'o microfone da ligação não está acessível',
              };
            }

            return {
              ok: false,
              codigo: 'ALVO_INVALIDO',
              detalhe: 'operação desconhecida',
            };
          },
          o,
          corpo
        ),
        LIMITE_OP[o] || 10000,
        'call-' + o
      );

    const vigia: any = op === 'offer' ? vigiarConsentimento(page) : null;
    let resposta: any;
    try {
      if (op === 'state' || op === 'offer' || op === 'accept')
        await manterFoco(page);
      resposta = await rodar(op);
    } finally {
      if (vigia) {
        // Chamada que não saiu: fecha o diálogo ainda aberto, senão a próxima tentativa trava.
        const falhou = !(resposta && resposta.ok);
        const clicou: boolean = await vigia.parar(falhou);
        if (
          resposta &&
          typeof resposta === 'object' &&
          !resposta.ok &&
          resposta.detalhe
        ) {
          if (clicou)
            resposta.detalhe +=
              ' | o diálogo de confirmação da chamada apareceu e foi confirmado automaticamente';
          if (falhou && resposta.codigo === 'NAO_INICIOU') {
            try {
              const tela = await diagnosticoTela(page);
              if (tela) resposta.detalhe += ' | tela: ' + tela;
            } catch (e) {}
          }
        }
      }
    }
    return res.status(200).json({ status: 'success', response: resposta });
  } catch (error: any) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: error?.message || String(error),
      error: String(error),
    });
  }
}
