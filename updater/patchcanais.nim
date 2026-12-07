## patchcanais.nim - código injetado no wppconnect-server para os canais (newsletters) que o usuário segue.
## PATCH_CANAL_TS      -> src/lzCanal.ts (espelho em wppconnect-server/src, conferido em tests/test_canais.nim)
## PATCH_CANAL_CTRL_TS -> fim de src/controller/deviceController.ts (junto com os outros patches)
## Usa os módulos do próprio WhatsApp Web: NewsletterStore, WAWebChatLoadMessages, reações de canal etc.

const
  MARCA_CANAL* = "canalV1"   ## igual a LZ_CANAL_VER no TS; mude os dois para forçar recompilação

  ROTAS_CANAL* = [
    ("canais-lz", "canaisLz"),   # lista dos canais seguidos, com prévia
    ("canal-info", "canalInfoLz"),   # descrição, seguidores, verificado
    ("canal-anteriores", "canalAnterioresLz"),   # carrega atualizações mais antigas
    ("canal-lido", "canalLidoLz"),   # marca o canal como lido
    ("canal-reacoes", "canalReacoesLz"),   # reações e visualizações de uma atualização
    ("canal-reagir", "canalReagirLz"),   # reage com emoji
    ("canal-silenciar", "canalSilenciarLz"),   # silencia / ativa o som
    ("canal-seguir", "canalSeguirLz"),   # segue / deixa de seguir
    ("canal-procurar", "canalProcurarLz")   # procura canais no diretório
  ]

  PATCH_CANAL_TS* = """
import { Request, Response } from 'express';

export const LZ_CANAL_VER = 'canalV1';

/**
 * Channels (WhatsApp newsletters) the user follows: list with preview, older updates, mark as read,
 * info, reactions, react, mute, follow/unfollow and directory search. Uses WA Web's own modules.
 */
async function avaliar(
  req: Request,
  res: Response,
  fn: (a: any) => any,
  arg: any
) {
  try {
    const response = await req.client.page.evaluate(fn as any, arg);
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    return res
      .status(500)
      .json({ status: 'error', message: String(error?.message || error) });
  }
}

function corpo(req: Request): any {
  return (req.body as any) || {};
}

export async function lzCanais(req: Request, res: Response) {
  return avaliar(
    req,
    res,
    () => {
      const W: any = (window as any).WPP;
      const lista: any[] =
        W?.whatsapp?.NewsletterStore?.getModelsArray?.() || [];
      const canais = lista.map((c: any) => {
        const md: any = c.newsletterMetadata || {};
        let ultima: any = null;
        try {
          const ms: any[] = c.msgs?.getModelsArray?.() || [];
          const m: any = ms[ms.length - 1];
          if (m)
            ultima = {
              tipo: String(m.type || ''),
              texto: String(
                m.type === 'chat' ? m.body || '' : m.caption || m.pollName || ''
              ).slice(0, 300),
              mime: String(m.mimetype || ''),
              duracao: Number(m.duration || 0),
              t: Number(m.t || 0),
            };
        } catch (e) {}
        const mute = Number(c.muteExpiration || 0);
        return {
          id: String(c.id?._serialized || c.id || ''),
          nome: String(c.name || md.name || ''),
          naoLidas: Math.max(0, Number(c.unreadCount || 0)),
          t: Number(c.t || 0),
          verificado: !!md.verified,
          silenciado: mute !== 0,
          ultima,
        };
      });
      return { ok: true, canais };
    },
    null
  );
}

export async function lzCanalInfo(req: Request, res: Response) {
  return avaliar(
    req,
    res,
    async (id: string) => {
      const W: any = (window as any).WPP;
      const c: any = W?.whatsapp?.NewsletterStore?.get?.(id);
      if (!c) return { ok: false, codigo: 'sem_canal' };
      const md: any = c.newsletterMetadata || {};
      const mute = Number(c.muteExpiration || 0);
      return {
        ok: true,
        id,
        nome: String(c.name || md.name || ''),
        descricao: String(md.description || ''),
        seguidores: Number(md.size || 0),
        verificado: !!md.verified,
        silenciado: mute !== 0,
        papel: String(md.membershipType || ''),
        link: md.inviteCode
          ? 'https://whatsapp.com/channel/' + String(md.inviteCode)
          : '',
        site: String(md.website || ''),
        criado: Number(md.creationTime || 0),
      };
    },
    String(corpo(req).id || '')
  );
}

export async function lzCanalAnteriores(req: Request, res: Response) {
  return avaliar(
    req,
    res,
    async (id: string) => {
      const W: any = (window as any).WPP;
      const rq: any = (window as any).require;
      const c: any = W?.whatsapp?.NewsletterStore?.get?.(id);
      if (!c) return { ok: false, codigo: 'sem_canal' };
      const antes = Number(c.msgs?.length || 0);
      let novas = 0;
      try {
        const L = rq('WAWebChatLoadMessages');
        const r = await L.loadEarlierMsgs({ chat: c });
        novas = Array.isArray(r) ? r.length : 0;
      } catch (e: any) {
        return { ok: false, codigo: 'falhou', erro: String(e?.message || e) };
      }
      return {
        ok: true,
        novas,
        total: Number(c.msgs?.length || antes),
        fim: novas === 0,
      };
    },
    String(corpo(req).id || '')
  );
}

export async function lzCanalLido(req: Request, res: Response) {
  return avaliar(
    req,
    res,
    async (id: string) => {
      const W: any = (window as any).WPP;
      const c: any = W?.whatsapp?.NewsletterStore?.get?.(id);
      if (!c) return { ok: false, codigo: 'sem_canal' };
      try {
        await W.chat.markIsRead(id);
      } catch (e: any) {
        return { ok: false, codigo: 'falhou', erro: String(e?.message || e) };
      }
      return { ok: true, naoLidas: Math.max(0, Number(c.unreadCount || 0)) };
    },
    String(corpo(req).id || '')
  );
}

export async function lzCanalReacoes(req: Request, res: Response) {
  return avaliar(
    req,
    res,
    async (msgId: string) => {
      const W: any = (window as any).WPP;
      const rq: any = (window as any).require;
      let msg: any = null;
      try {
        msg = W.whatsapp.MsgStore.get(msgId);
      } catch (e) {}
      if (!msg) {
        try {
          msg = await W.chat.getMessageById(msgId);
        } catch (e) {}
      }
      if (!msg) return { ok: false, codigo: 'sem_mensagem' };
      const reacoes: any[] = [];
      let minha = '';
      try {
        const D = rq('WAWebdbCRUDOperationsNewsletterReaction');
        const r: any = await D.getNewsletterReaction(msg.id.toString());
        const mapa: any = r?.emojiCountMap;
        if (mapa && typeof mapa.forEach === 'function')
          mapa.forEach((n: any, emoji: any) =>
            reacoes.push({ emoji: String(emoji), n: Number(n || 0) })
          );
      } catch (e) {}
      try {
        const C = rq(
          'WAWebNewsletterReactionCollection'
        ).NewsletterMessageReactionsCollection;
        const mr: any = C?.get?.(msg.id);
        minha = String(mr?.myReaction?.reactionCode || mr?.reactionCode || '');
      } catch (e) {}
      reacoes.sort((a, b) => b.n - a.n);
      return {
        ok: true,
        reacoes,
        minha,
        visualizacoes: Number(msg.viewCount || 0),
        encaminhamentos: Number(msg.forwardsCount || 0),
      };
    },
    String(corpo(req).msgId || '')
  );
}

export async function lzCanalReagir(req: Request, res: Response) {
  const b = corpo(req);
  return avaliar(
    req,
    res,
    async (a: any) => {
      const W: any = (window as any).WPP;
      const rq: any = (window as any).require;
      let msg: any = null;
      try {
        msg = W.whatsapp.MsgStore.get(a.msgId);
      } catch (e) {}
      if (!msg) {
        try {
          msg = await W.chat.getMessageById(a.msgId);
        } catch (e) {}
      }
      if (!msg) return { ok: false, codigo: 'sem_mensagem' };
      const S = rq('WAWebNewsletterSendReactionAction');
      const r: any = await S.sendNewsletterReaction(msg, a.emoji);
      const txt = String(r?.messageSendResult || r || '');
      if (/ERROR|CANCEL/i.test(txt))
        return { ok: false, codigo: 'nao_permitido', resultado: txt };
      return { ok: true };
    },
    { msgId: String(b.msgId || ''), emoji: String(b.emoji || '') }
  );
}

export async function lzCanalSilenciar(req: Request, res: Response) {
  const b = corpo(req);
  return avaliar(
    req,
    res,
    async (a: any) => {
      const W: any = (window as any).WPP;
      await W.newsletter.mute(a.id, a.silenciar);
      return { ok: true };
    },
    { id: String(b.id || ''), silenciar: b.silenciar !== false }
  );
}

export async function lzCanalSeguir(req: Request, res: Response) {
  const b = corpo(req);
  return avaliar(
    req,
    res,
    async (a: any) => {
      const W: any = (window as any).WPP;
      const ok = a.seguir
        ? await W.newsletter.follow(a.id)
        : await W.newsletter.unfollow(a.id);
      return { ok: ok !== false };
    },
    { id: String(b.id || ''), seguir: b.seguir !== false }
  );
}

export async function lzCanalProcurar(req: Request, res: Response) {
  return avaliar(
    req,
    res,
    async (texto: string) => {
      const W: any = (window as any).WPP;
      const r: any = await W.newsletter.search(texto, { limit: 50 });
      const seguidos = new Set(
        (W?.whatsapp?.NewsletterStore?.getModelsArray?.() || []).map((c: any) =>
          String(c.id?._serialized || c.id || '')
        )
      );
      const canais = (r?.newsletters || []).map((n: any) => ({
        id: String(n.idJid || ''),
        nome: String(n.name || ''),
        descricao: String(n.description || '').slice(0, 500),
        seguidores: Number(n.subscribersCount || 0),
        verificado: String(n.verification || '').toUpperCase() === 'VERIFIED',
        seguindo: seguidos.has(String(n.idJid || '')),
      }));
      return { ok: true, canais };
    },
    String(corpo(req).texto || '')
  );
}
"""

  PATCH_CANAL_CTRL_TS* = """
const lzCanal: any = require('../lzCanal');

export async function canaisLz(req: Request, res: Response) { return lzCanal.lzCanais(req, res); }
export async function canalInfoLz(req: Request, res: Response) { return lzCanal.lzCanalInfo(req, res); }
export async function canalAnterioresLz(req: Request, res: Response) { return lzCanal.lzCanalAnteriores(req, res); }
export async function canalLidoLz(req: Request, res: Response) { return lzCanal.lzCanalLido(req, res); }
export async function canalReacoesLz(req: Request, res: Response) { return lzCanal.lzCanalReacoes(req, res); }
export async function canalReagirLz(req: Request, res: Response) { return lzCanal.lzCanalReagir(req, res); }
export async function canalSilenciarLz(req: Request, res: Response) { return lzCanal.lzCanalSilenciar(req, res); }
export async function canalSeguirLz(req: Request, res: Response) { return lzCanal.lzCanalSeguir(req, res); }
export async function canalProcurarLz(req: Request, res: Response) { return lzCanal.lzCanalProcurar(req, res); }
"""
