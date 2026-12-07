## patchenquete.nim - código injetado no wppconnect-server para ler e votar em enquetes.
## PATCH_ENQUETE_TS      -> src/lzEnquete.ts
## PATCH_ENQUETE_CTRL_TS -> fim de src/controller/deviceController.ts (junto com os outros patches)
## Criar enquete usa a rota nativa send-poll-message; votos de outras pessoas chegam no webhook onpollresponse.

const
  MARCA_ENQUETE* = "enqueteV2"   ## força recompilação quando o patch muda

  ROTAS_ENQUETE* = [
    ("poll-info", "pollInfoLz"),   # pergunta, opções e votos (com nomes) de uma enquete
    ("poll-vote", "pollVoteLz")    # envia o meu voto (lista de opções; vazia = retirar o voto)
  ]

  PATCH_ENQUETE_TS* = "import { Request, Response } from 'express';\n\nexport const LZ_ENQUETE_VER = '" & MARCA_ENQUETE & "';\n" & """

/**
 * Poll question, options and current votes (with display names) for the LiteZapp poll window.
 */
export async function lzPollInfo(req: Request, res: Response) {
  const msgId = String((req.body as any)?.msgId || '');
  if (!msgId)
    return res
      .status(400)
      .json({ status: 'error', message: 'msgId obrigatório' });
  try {
    const response = await req.client.page.evaluate(async (id: string) => {
      const W: any = (window as any).WPP;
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
      const opcoes = (msg.pollOptions || []).map((o: any) => ({
        id: Number(o.localId),
        nome: String(o.name || ''),
      }));
      if (opcoes.length === 0) return { ok: false, codigo: 'nao_enquete' };
      let votos: any[] = [];
      try {
        votos = (await W.chat.getVotes(id))?.votes || [];
      } catch (e) {}
      const meus = new Set<string>();
      for (const f of [
        () => W.conn.getMyUserId(),
        () => W.conn.getMyUserLid?.(),
      ]) {
        try {
          const w = f();
          if (w) meus.add(String(w._serialized || w).split('@')[0]);
        } catch (e) {}
      }
      const nomeDe = (wid: any): string => {
        try {
          const c = W.whatsapp.ContactStore.get(wid);
          return String(
            c?.name || c?.formattedName || c?.pushname || c?.notifyName || ''
          );
        } catch (e) {
          return '';
        }
      };
      const lista = votos.map((v: any) => {
        const sid = String(v.sender?._serialized || v.sender || '');
        const ids: number[] = [];
        for (const k in v.selectedOptions || {})
          if (v.selectedOptions[k]) ids.push(Number(k));
        return {
          de: sid,
          nome: nomeDe(v.sender) || sid.split('@')[0],
          opcoes: ids,
          eu: !!v.sender?.isMe || meus.has(sid.split('@')[0]),
        };
      });
      return {
        ok: true,
        pergunta: String(msg.pollName || msg.body || ''),
        maximo: Number(msg.pollSelectableOptionsCount || 0),
        opcoes,
        votos: lista,
      };
    }, msgId);
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    return res
      .status(500)
      .json({ status: 'error', message: String(error?.message || error) });
  }
}

/**
 * Cast (or clear) my vote. WA-JS has no vote helper, so this uses WhatsApp Web's own vote action.
 */
export async function lzPollVote(req: Request, res: Response) {
  const msgId = String((req.body as any)?.msgId || '');
  const bruto: any[] = Array.isArray((req.body as any)?.opcoes)
    ? (req.body as any).opcoes
    : [];
  const opcoes = bruto.map(Number).filter((n) => Number.isInteger(n) && n >= 0);
  if (!msgId)
    return res
      .status(400)
      .json({ status: 'error', message: 'msgId obrigatório' });
  try {
    const response = await req.client.page.evaluate(
      async (id: string, sel: number[]) => {
        const W: any = (window as any).WPP;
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
        let mod: any = null;
        try {
          mod = (window as any).require?.('WAWebPollsSendVoteMsgAction');
        } catch (e) {}
        if (typeof mod?.sendVote !== 'function') {
          try {
            mod = W?.webpack?.search?.(
              (m: any) => typeof m?.sendVote === 'function'
            );
          } catch (e) {}
        }
        if (typeof mod?.sendVote !== 'function')
          return { ok: false, codigo: 'sem_voto' };
        if (mod.sendVote.length >= 2) {
          // Current WhatsApp Web: sendVote(pollMessage, Set of option localIds)
          await mod.sendVote(msg, new Set(sel));
        } else {
          await mod.sendVote({
            pollCreationMessage: msg,
            selectedOptionLocalIds: sel,
          });
        }
        return { ok: true };
      },
      msgId,
      opcoes
    );
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    return res
      .status(500)
      .json({ status: 'error', message: String(error?.message || error) });
  }
}"""

  PATCH_ENQUETE_CTRL_TS* = """
const lzEnq: any = require('../lzEnquete');

export async function pollInfoLz(req: Request, res: Response) { return lzEnq.lzPollInfo(req, res); }
export async function pollVoteLz(req: Request, res: Response) { return lzEnq.lzPollVote(req, res); }
"""
