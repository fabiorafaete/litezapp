## patchdados.nim - código injetado no wppconnect-server para a janela "Dados da conversa".
## PATCH_DADOS_TS      -> src/lzDados.ts (espelho em wppconnect-server/src, conferido em tests/test_dadosconversa.nim)
## PATCH_DADOS_CTRL_TS -> fim de src/controller/deviceController.ts (junto com os outros patches)
## Usa os módulos do próprio WhatsApp Web: ChatStore, ContactStore, favoritas (WAWebDBGetStarredMessagesForChat).

const
  MARCA_DADOS* = "dadosV1"   ## igual a LZ_DADOS_VER no TS; mude os dois para forçar recompilação

  ROTAS_DADOS* = [
    ("conversa-dados", "conversaDadosLz"),   # dados gerais, favoritas e participantes
    ("participante-acao", "participanteAcaoLz")   # remover / tornar admin / tirar admin
  ]

  PATCH_DADOS_TS* = """
import { Request, Response } from 'express';

export const LZ_DADOS_VER = 'dadosV1';

/**
 * "Dados da conversa": dados gerais do contato ou do grupo, estado da conversa, contagens, favoritas
 * e participantes (com ações de admin). Usa os módulos do próprio WhatsApp Web.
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

export async function lzConversaDados(req: Request, res: Response) {
  return avaliar(
    req,
    res,
    async (id: string) => {
      const W: any = (window as any).WPP;
      const rq: any = (window as any).require;
      const txt = (v: any) => String(v ?? '');
      const idDe = (w: any) => txt(w?._serialized || w?.toString?.() || w);
      const chat: any = W?.whatsapp?.ChatStore?.get?.(id);
      const grupo = id.endsWith('@g.us');
      const nomeDe = (jid: string) => {
        try {
          const c: any = W.whatsapp.ContactStore.get(jid);
          return txt(
            c?.name || c?.pushname || c?.verifiedName || c?.formattedName || ''
          );
        } catch (e) {
          return '';
        }
      };
      const out: any = {
        ok: true,
        id,
        tipo: grupo ? 'grupo' : 'contato',
        nome: txt(chat?.name || chat?.formattedTitle || nomeDe(id)),
      };
      if (chat) {
        const mute = Number(chat.muteExpiration || chat.mute?.expiration || 0);
        out.conversa = {
          silenciadoAte: mute,
          fixada: Number(chat.pin || 0) > 0,
          arquivada: !!chat.archive,
          trancada: !!chat.isLocked,
          temporarias: Number(
            chat.ephemeralDuration || chat.groupMetadata?.ephemeralDuration || 0
          ),
        };
        out.contagem = {
          midia: Number(chat.mediaCount || 0),
          links: Number(chat.linkCount || 0),
          docs: Number(chat.docCount || 0),
        };
      }
      try {
        const G = rq('WAWebDBGetStarredMessagesForChat');
        const lista: any[] =
          (await G.getStarredMessagesForChat(chat?.id || id, 300)) || [];
        out.favoritas = lista.map((m: any) => ({
          id: idDe(m.id),
          t: Number(m.t || 0),
          tipo: txt(m.type),
          eu: !!m.id?.fromMe,
          autor: grupo ? idDe(m.author || '') : '',
          texto: txt(
            m.type === 'chat' ? m.body : m.caption || m.filename || ''
          ).slice(0, 300),
        }));
      } catch (e) {
        out.favoritas = [];
      }
      if (grupo) {
        const gm: any = chat?.groupMetadata || {};
        const dono = idDe(gm.owner || '');
        let euAdmin = false;
        try {
          euAdmin = !!(await W.group.iAmAdmin(id));
        } catch (e) {}
        let pai = '';
        try {
          const p = idDe(gm.parentGroup || '');
          if (p) pai = txt(W.whatsapp.ChatStore.get(p)?.name || '');
        } catch (e) {}
        const participantes: any[] = [];
        try {
          const meu = idDe(W.conn.getMyUserId?.() || '');
          const meuLid = idDe(W.conn.getMyUserLid?.() || '');
          const ps: any[] = gm.participants?.getModelsArray?.() || [];
          for (const p of ps) {
            const pid = idDe(p.id);
            let numero = pid.split('@')[0];
            try {
              const c: any = W.whatsapp.ContactStore.get(pid);
              const pn = idDe(c?.phoneNumber || '');
              if (pn) numero = pn.split('@')[0];
            } catch (e) {}
            participantes.push({
              id: pid,
              numero,
              nome: nomeDe(pid),
              admin: !!(p.isAdmin || p.isSuperAdmin),
              dono: !!p.isSuperAdmin,
              eu: pid === meu || pid === meuLid,
            });
          }
        } catch (e) {}
        let link = '';
        if (euAdmin) {
          try {
            const code = await W.group.getInviteCode(id);
            if (code) link = 'https://chat.whatsapp.com/' + txt(code);
          } catch (e) {}
        }
        out.grupo = {
          descricao: txt(gm.desc || ''),
          criadoEm: Number(gm.creation || 0),
          criador: dono,
          criadorNome: dono ? nomeDe(dono) : '',
          tamanho: Number(gm.size || participantes.length || 0),
          euAdmin,
          soAdminsEnviam: !!gm.announce,
          soAdminsEditam: !!gm.restrict,
          comunidade: pai,
          link,
          participantes,
        };
      } else {
        const c: any = W?.whatsapp?.ContactStore?.get?.(id) || {};
        let recado = '';
        try {
          const s: any = await W.contact.getStatus(id);
          recado = typeof s === 'string' ? s : txt(s?.status || '');
        } catch (e) {}
        const comum: string[] = [];
        try {
          const gs: any[] = (await W.contact.getCommonGroups(id)) || [];
          for (const g of gs.slice(0, 30)) {
            const gid = idDe(g?.id || g);
            const n = txt(W.whatsapp.ChatStore.get(gid)?.name || '');
            if (n) comum.push(n);
          }
        } catch (e) {}
        const comercial: any = {};
        if (c.isBusiness) {
          try {
            const bp: any = await W.contact.getBusinessProfile(id);
            comercial.descricao = txt(bp?.description || '');
            comercial.email = txt(bp?.email || '');
            comercial.endereco = txt(bp?.address || '');
            comercial.sites = (bp?.website || [])
              .map((w: any) => txt(w?.url || w))
              .filter((w: string) => !!w);
          } catch (e) {}
        }
        out.contato = {
          nomeSalvo: txt(c.name || ''),
          perfil: txt(c.pushname || c.verifiedName || ''),
          telefone:
            idDe(c.phoneNumber || '').split('@')[0] ||
            (id.endsWith('@c.us') ? id.split('@')[0] : ''),
          recado,
          comercial: !!c.isBusiness,
          verificado: txt(c.verifiedName || ''),
          bloqueado: !!c.isContactBlocked,
          usuario: txt(c.username || ''),
          gruposEmComum: comum,
          dadosComerciais: comercial,
        };
      }
      return out;
    },
    String(corpo(req).id || '')
  );
}

export async function lzParticipanteAcao(req: Request, res: Response) {
  const b = corpo(req);
  return avaliar(
    req,
    res,
    async (a: any) => {
      const W: any = (window as any).WPP;
      if (a.acao === 'remover')
        await W.group.removeParticipants(a.grupo, [a.participante]);
      else if (a.acao === 'promover')
        await W.group.promoteParticipants(a.grupo, [a.participante]);
      else if (a.acao === 'rebaixar')
        await W.group.demoteParticipants(a.grupo, [a.participante]);
      else return { ok: false, codigo: 'acao_invalida' };
      return { ok: true };
    },
    {
      grupo: String(b.grupo || ''),
      participante: String(b.participante || ''),
      acao: String(b.acao || ''),
    }
  );
}
"""

  PATCH_DADOS_CTRL_TS* = """
const lzDados: any = require('../lzDados');

export async function conversaDadosLz(req: Request, res: Response) { return lzDados.lzConversaDados(req, res); }
export async function participanteAcaoLz(req: Request, res: Response) { return lzDados.lzParticipanteAcao(req, res); }
"""
