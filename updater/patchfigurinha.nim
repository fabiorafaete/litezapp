## patchfigurinha.nim - código injetado no wppconnect-server para figurinhas com som (2026).
## PATCH_FIGURINHA_TS      -> src/lzFigurinha.ts (espelho em wppconnect-server/src, conferido em tests/test_figurinhas.nim)
## PATCH_FIGURINHA_CTRL_TS -> fim de src/controller/deviceController.ts (junto com os outros patches)
## Tocar o som (WAWebStickerSoundLink), favoritar (WAWebFavoriteStickerAction), listar as favoritas e enviar
## (WAWebSendStickerAction), como o próprio WhatsApp Web faz.

const
  MARCA_FIGURINHA* = "figurinhaV2"   ## igual a LZ_FIGURINHA_VER no TS; mude os dois para forçar recompilação

  ROTAS_FIGURINHA* = [
    ("sticker-audio", "stickerAudioLz"),          # som (base64) de uma figurinha (mensagem ou favorita)
    ("sticker-favorite", "stickerFavoriteLz"),    # favoritar / desfavoritar
    ("sticker-favorites", "stickerFavoritesLz"),  # lista das favoritas do WhatsApp
    ("sticker-send", "stickerSendLz")             # envia uma favorita (com o som)
  ]

  PATCH_FIGURINHA_TS* = """
import * as crypto from 'crypto';
import { Request, Response } from 'express';
import * as https from 'https';

export const LZ_FIGURINHA_VER = 'figurinhaV2';

/**
 * Sound sticker (figurinha com som, WhatsApp 2026): finds the audio linked to a sticker message,
 * downloads and decrypts it, and returns it as base64 so LiteZapp can play it.
 */
export async function lzStickerAudio(req: Request, res: Response) {
  const msgId = String((req.body as any)?.msgId || '');
  const filehash = String((req.body as any)?.filehash || '');
  if (!msgId && !filehash)
    return res
      .status(400)
      .json({ status: 'error', message: 'msgId ou filehash obrigatório' });
  try {
    const info: any = await req.client.page.evaluate(
      async (id: string, fh: string) => {
        const W: any = (window as any).WPP;
        const rq: any = (window as any).require;
        let som: any = null;
        let rotulo = '';
        if (fh) {
          // Figurinha favorita: o som fica guardado no próprio modelo da coleção.
          let fav: any = null;
          try {
            const C = rq?.(
              'WAWebFavoriteStickerCollection'
            )?.FavoriteStickerCollection;
            const lista: any[] = C?.getModelsArray?.() || C?.models || [];
            fav = lista.find((m: any) => String(m.filehash || m.id) === fh);
          } catch (e) {}
          if (!fav) return { ok: false, codigo: 'sem_mensagem' };
          rotulo = String(fav.mediaData?.accessibilityLabel || '');
          som = fav.stickerAudio || null;
        } else {
          let msg: any = null;
          try {
            msg = W?.whatsapp?.MsgStore?.get?.(id);
          } catch (e) {}
          if (!msg) {
            try {
              msg = await W.chat.getMessageById(id);
            } catch (e) {}
          }
          if (!msg) return { ok: false, codigo: 'sem_mensagem' };
          rotulo = String(
            msg.mediaData?.accessibilityLabel || msg.accessibilityLabel || ''
          );
          try {
            const L = rq?.('WAWebStickerSoundLink');
            if (typeof L?.getLinkedStickerAudio === 'function')
              som = await L.getLinkedStickerAudio(msg);
          } catch (e) {}
          if (!som)
            som = msg.stickerAudio || msg.mediaData?.stickerAudio || null;
        }
        if (!som) return { ok: false, codigo: 'sem_som', rotulo };
        const b64 = (v: any): string => {
          if (!v) return '';
          if (typeof v === 'string') return v;
          try {
            const u8 = v instanceof Uint8Array ? v : new Uint8Array(v);
            let s = '';
            for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]);
            return btoa(s);
          } catch (e) {
            return '';
          }
        };
        const fontes = [som, som?.mediaData, som?.audio, som?.audio?.mediaData];
        const campo = (k: string): any => {
          for (const f of fontes) {
            if (!f) continue;
            try {
              const v = typeof f.get === 'function' ? f.get(k) : undefined;
              if (v !== undefined && v !== null && v !== '') return v;
            } catch (e) {}
            if (f[k] !== undefined && f[k] !== null && f[k] !== '') return f[k];
          }
          return undefined;
        };
        return {
          ok: true,
          rotulo,
          chave: b64(campo('mediaKey')),
          caminho: String(campo('directPath') || ''),
          url: String(
            campo('clientUrl') ||
              campo('deprecatedMms3Url') ||
              campo('url') ||
              ''
          ),
          mime: String(campo('mimetype') || ''),
          chaves: Object.keys(som).slice(0, 40),
        };
      },
      msgId,
      filehash
    );
    if (!info?.ok)
      return res.status(200).json({ status: 'success', response: info });

    let alvo = '';
    try {
      const u = new URL(String(info.url || ''));
      if (u.protocol === 'https:' && /\.whatsapp\.net$/i.test(u.hostname))
        alvo = u.toString();
    } catch (e) {}
    if (!alvo && String(info.caminho || '').startsWith('/'))
      alvo = 'https://mmg.whatsapp.net' + info.caminho;
    if (!info.chave || !alvo)
      return res.status(200).json({
        status: 'success',
        response: { ok: false, codigo: 'sem_campos', chaves: info.chaves },
      });

    const cifrado = await baixar(alvo);
    const claro = decifrarAudio(cifrado, info.chave);
    return res.status(200).json({
      status: 'success',
      response: {
        ok: true,
        rotulo: info.rotulo,
        mime: info.mime,
        base64: claro.toString('base64'),
      },
    });
  } catch (error: any) {
    return res
      .status(500)
      .json({ status: 'error', message: String(error?.message || error) });
  }
}

function baixar(url: string): Promise<Buffer> {
  return new Promise((ok, falha) => {
    const r = https.get(url, { timeout: 20000 }, (resp: any) => {
      if (resp.statusCode !== 200) {
        resp.resume();
        return falha(new Error('Download do som: HTTP ' + resp.statusCode));
      }
      const partes: Buffer[] = [];
      let total = 0;
      resp.on('data', (c: Buffer) => {
        total += c.length;
        if (total > 8 * 1024 * 1024) {
          r.destroy(new Error('Som da figurinha grande demais'));
          return;
        }
        partes.push(c);
      });
      resp.on('end', () => ok(Buffer.concat(partes)));
      resp.on('error', falha);
    });
    r.on('timeout', () => r.destroy(new Error('Tempo esgotado no download')));
    r.on('error', falha);
  });
}

function decifrarAudio(dados: Buffer, chaveB64: string): Buffer {
  if (dados.length <= 10) throw new Error('Som da figurinha incompleto');
  const exp = Buffer.from(
    crypto.hkdfSync(
      'sha256',
      Buffer.from(chaveB64, 'base64'),
      Buffer.alloc(32),
      'WhatsApp Audio Keys',
      112
    )
  );
  const iv = exp.subarray(0, 16);
  const corpo = dados.subarray(0, dados.length - 10);
  const mac = crypto.createHmac('sha256', exp.subarray(48, 80));
  mac.update(iv);
  mac.update(corpo);
  if (
    !mac
      .digest()
      .subarray(0, 10)
      .equals(dados.subarray(dados.length - 10))
  )
    throw new Error('Falha na verificação do som da figurinha');
  const d = crypto.createDecipheriv('aes-256-cbc', exp.subarray(16, 48), iv);
  return Buffer.concat([d.update(corpo), d.final()]);
}

async function acharFavorita(page: any, fh: string): Promise<boolean> {
  return page.evaluate((h: string) => {
    const C = (window as any).require?.(
      'WAWebFavoriteStickerCollection'
    )?.FavoriteStickerCollection;
    const lista: any[] = C?.getModelsArray?.() || C?.models || [];
    return lista.some((m: any) => String(m.filehash || m.id) === h);
  }, fh);
}

/**
 * Add (or remove) the sticker of a message to WhatsApp's own favorite stickers (synced with the phone).
 */
export async function lzStickerFavorite(req: Request, res: Response) {
  const msgId = String((req.body as any)?.msgId || '');
  const filehash = String((req.body as any)?.filehash || '');
  const favoritar = (req.body as any)?.favoritar !== false;
  try {
    const response = await req.client.page.evaluate(
      async (id: string, fh: string, fav: boolean) => {
        const W: any = (window as any).WPP;
        const rq: any = (window as any).require;
        const A = rq?.('WAWebFavoriteStickerAction');
        if (!A) return { ok: false, codigo: 'sem_favoritas' };
        if (!fav && fh) {
          const C = rq?.(
            'WAWebFavoriteStickerCollection'
          )?.FavoriteStickerCollection;
          const lista: any[] = C?.getModelsArray?.() || C?.models || [];
          const m = lista.find((x: any) => String(x.filehash || x.id) === fh);
          if (!m) return { ok: false, codigo: 'sem_mensagem' };
          await A.removeStickerFromFavorites(m);
          return { ok: true, filehash: fh };
        }
        let msg: any = null;
        try {
          msg = W?.whatsapp?.MsgStore?.get?.(id);
        } catch (e) {}
        if (!msg) {
          try {
            msg = await W.chat.getMessageById(id);
          } catch (e) {}
        }
        if (!msg) return { ok: false, codigo: 'sem_mensagem' };
        if (msg.type !== 'sticker')
          return { ok: false, codigo: 'nao_figurinha' };
        if (fav) await A.addStickerMsgsToFavorites([msg]);
        else await A.removeStickerMsgFromFavorites(msg);
        return { ok: true, filehash: String(msg.filehash || '') };
      },
      msgId,
      filehash,
      favoritar
    );
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    return res
      .status(500)
      .json({ status: 'error', message: String(error?.message || error) });
  }
}

/**
 * WhatsApp's favorite stickers: id (filehash), whether it has sound and its description.
 */
export async function lzStickerFavorites(req: Request, res: Response) {
  try {
    const response = await req.client.page.evaluate(() => {
      const C = (window as any).require?.(
        'WAWebFavoriteStickerCollection'
      )?.FavoriteStickerCollection;
      if (!C) return { ok: false, codigo: 'sem_favoritas' };
      const lista: any[] = C.getModelsArray?.() || C.models || [];
      return {
        ok: true,
        figurinhas: lista.map((m: any) => ({
          id: String(m.filehash || m.id || ''),
          som: !!m.stickerAudio,
          rotulo: String(m.mediaData?.accessibilityLabel || ''),
        })),
      };
    });
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    return res
      .status(500)
      .json({ status: 'error', message: String(error?.message || error) });
  }
}

/**
 * Send one of the favorite stickers (with its sound, if any) to a chat, the way WhatsApp Web does.
 */
export async function lzStickerSend(req: Request, res: Response) {
  const chatId = String((req.body as any)?.chatId || '');
  const filehash = String((req.body as any)?.filehash || '');
  if (!chatId || !filehash)
    return res
      .status(400)
      .json({ status: 'error', message: 'chatId e filehash obrigatórios' });
  try {
    if (!(await acharFavorita(req.client.page, filehash)))
      return res.status(200).json({
        status: 'success',
        response: { ok: false, codigo: 'sem_mensagem' },
      });
    const response = await req.client.page.evaluate(
      async (cid: string, fh: string) => {
        const W: any = (window as any).WPP;
        const rq: any = (window as any).require;
        const C = rq?.(
          'WAWebFavoriteStickerCollection'
        )?.FavoriteStickerCollection;
        const lista: any[] = C?.getModelsArray?.() || C?.models || [];
        const fig = lista.find((x: any) => String(x.filehash || x.id) === fh);
        const S = rq?.('WAWebSendStickerAction');
        if (!fig || typeof S?.sendStickerToChat !== 'function')
          return { ok: false, codigo: 'sem_envio' };
        let chat: any = null;
        try {
          chat = W.whatsapp.ChatStore.get(cid);
        } catch (e) {}
        if (!chat) {
          try {
            chat = await W.chat.find(cid);
          } catch (e) {}
        }
        if (!chat) return { ok: false, codigo: 'sem_conversa' };
        await S.sendStickerToChat(chat, fig, {});
        return { ok: true };
      },
      chatId,
      filehash
    );
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    return res
      .status(500)
      .json({ status: 'error', message: String(error?.message || error) });
  }
}"""

  PATCH_FIGURINHA_CTRL_TS* = """
const lzFig: any = require('../lzFigurinha');

export async function stickerAudioLz(req: Request, res: Response) { return lzFig.lzStickerAudio(req, res); }
export async function stickerFavoriteLz(req: Request, res: Response) { return lzFig.lzStickerFavorite(req, res); }
export async function stickerFavoritesLz(req: Request, res: Response) { return lzFig.lzStickerFavorites(req, res); }
export async function stickerSendLz(req: Request, res: Response) { return lzFig.lzStickerSend(req, res); }
"""
