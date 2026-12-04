## atualizar.nim - Atualização da API + complementos (Chrome portátil) com progresso por tela e voz
import std/[json, os, osproc, strutils, times, math]
import winim/lean
import acessibilidade, wppapi, patchmidia, patchchamadas

const
  URL_RELEASE_API = "https://api.github.com/repos/wppconnect-team/wppconnect-server/releases/latest"
  MARCA_PATCH = "pinV36"   ## igual ao ver: 'pinV36' do pinMessage; mude os dois juntos para forçar a recompilação
  PATCH_PRESENCA = """
export async function getPresenceInfo(req: Request, res: Response) {
  const { phone } = req.params;
  const rawId = phone.includes('@') ? phone : phone + '@c.us';
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(async (id0: string) => {
      const W: any = (window as any).WPP;
      const out: any = { isOnline: null, lastSeen: null, state: null, tried: [] };
      const ids: string[] = [];
      const add = (x: any) => {
        const s = x && (x._serialized || String(x));
        if (s && !ids.includes(s)) ids.push(s);
      };
      add(id0);
      try {
        const entry = await W.contact?.getPnLidEntry?.(id0);
        if (entry) { add(entry.lid); add(entry.phoneNumber); }
      } catch (e) {}

      const store = W.whatsapp?.PresenceStore;
      for (const id of ids) {
        const info: any = { id };
        try {
          const wid = W.whatsapp.WidFactory.createWid(id);
          let p: any = store?.get?.(wid);
          if (!p && store?.find) p = await store.find(wid);
          info.has = !!p;
          if (p) {
            const a = p.attributes || p;
            info.keys = Object.keys(a || {});
            info.t = p.t ?? a.t ?? p.chatstate?.t ?? null;
            info.isOnline = p.isOnline ?? a.isOnline ?? null;
            info.type = p.chatstate?.type ?? a.state ?? null;
            if (out.lastSeen == null && info.t) out.lastSeen = Number(info.t);
            if (out.isOnline == null && typeof info.isOnline === 'boolean') out.isOnline = info.isOnline;
            if (out.state == null && info.type) out.state = String(info.type);
          }
          try {
            const f = W.chat?.getLastSeen;
            if (f) info.fnLast = await f.call(W.chat, id);
          } catch (e) { info.fnLastErr = String(e); }
          if (out.lastSeen == null && typeof info.fnLast === 'number') out.lastSeen = info.fnLast;
        } catch (e) { info.err = String(e); }
        out.tried.push(info);
      }
      if (out.lastSeen && out.lastSeen > 9999999999) out.lastSeen = Math.floor(out.lastSeen / 1000);
      return out;
    }, rawId);
    res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({ status: 'error', response: 'Error on get presence info', error: String(error) });
  }
}
"""
  PATCH_MUTE_TS = """
export async function muteChatWa(req: Request, res: Response) {
  const { phone, isGroup = false, duration } = req.body;
  const segundos = Number(duration);
  if (!phone || !Number.isFinite(segundos) || segundos <= 0) {
    return res.status(400).json({ status: 'error', message: 'Parameters phone and duration (seconds) are required' });
  }
  try {
    const page = (req.client as any).page;
    const response: any[] = [];
    for (const contato of contactToArray(phone, isGroup)) {
      response.push(
        await page.evaluate(
          async (chatId: string, dur: number) => {
            const W: any = (window as any).WPP;
            if (!W?.chat?.mute) throw new Error('WPP.chat.mute indisponível');
            const r = await W.chat.mute(chatId, { duration: dur });
            return { id: chatId, isMuted: !!r?.isMuted, expiration: r?.expiration ?? null };
          },
          `${contato}`,
          segundos
        )
      );
    }
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({ status: 'error', message: (error as any)?.message || 'Error on mute chat', error: String(error) });
  }
}

export async function unmuteChatWa(req: Request, res: Response) {
  const { phone, isGroup = false } = req.body;
  if (!phone) {
    return res.status(400).json({ status: 'error', message: 'Parameter phone is required' });
  }
  try {
    const page = (req.client as any).page;
    const response: any[] = [];
    for (const contato of contactToArray(phone, isGroup)) {
      response.push(
        await page.evaluate(async (chatId: string) => {
          const W: any = (window as any).WPP;
          if (!W?.chat?.unmute) throw new Error('WPP.chat.unmute indisponível');
          await W.chat.unmute(chatId);
          return { id: chatId, isMuted: false };
        }, `${contato}`)
      );
    }
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({ status: 'error', message: (error as any)?.message || 'Error on unmute chat', error: String(error) });
  }
}
"""
  PATCH_COMUNIDADE_TS = """
export const lzComunidadeC6 = 1; // versão do patch de comunidade: mude o nome (C4, C5...) junto com o check em patchCompilado
export async function communityInfoWa(req: Request, res: Response) {
  const { phone, parent } = req.body;
  if (!phone || !parent) {
    return res.status(400).json({ status: 'error', message: 'Parameters phone (avisos) and parent (comunidade) are required' });
  }
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(async (avisos: string, pai: string) => {
      const W: any = (window as any).WPP;
      const ws: any = W?.whatsapp;
      const wid = (x: any): any => (x == null ? null : (x._serialized ?? (x.toString ? x.toString() : String(x))));
      const itens = (a: any): any[] => {
        if (a == null) return [];
        if (Array.isArray(a)) return a;
        if (a.models) return a.models;
        if (a instanceof Map) return Array.from(a.values());
        if (typeof a.forEach === 'function') { const r: any[] = []; a.forEach((v: any) => r.push(v)); return r; }
        for (const k of ['subgroups', 'groups', 'linkedGroups', 'unjoinedSubgroups', 'data']) {
          if (a[k] != null && a[k] !== a) { const r = itens(a[k]); if (r.length) return r; }
        }
        return [];
      };
      const resumo = (x: any): any => {
        if (x == null) return { tipo: String(x) };
        const o: any = { tipo: typeof x, ctor: x?.constructor?.name ?? null };
        if (Array.isArray(x)) o.len = x.length;
        else if (x.models) o.len = x.models.length;
        else if (x instanceof Map) o.len = x.size;
        else if (typeof x === 'object') o.chaves = Object.keys(x).slice(0, 12);
        return o;
      };
      const tenta = async (f: () => any): Promise<any> => {
        try { return await f(); } catch (e) { return null; }
      };
      const metaDe = (id: any): any => { try { return ws?.GroupMetadataStore?.get?.(String(id)); } catch (e) { return null; } };
      const out: any = { avisos, parent: pai, souAdmin: null, joined: [], unjoined: [], erros: [] };
      await tenta(() => W.group.ensureGroupAndParticipants(avisos));
      if (pai !== avisos) await tenta(() => W.group.ensureGroupAndParticipants(pai));
      const admAvisos = await tenta(() => W.group.iAmAdmin(avisos));
      const admPai = pai !== avisos ? await tenta(() => W.group.iAmAdmin(pai)) : null;
      const conhecidos = [admAvisos, admPai].filter((v: any) => typeof v === 'boolean');
      out.souAdminAvisos = typeof admAvisos === 'boolean' ? admAvisos : null;
      out.souAdminComunidade = typeof admPai === 'boolean' ? admPai : null;
      out.souAdmin = conhecidos.length ? conhecidos.some((v: any) => v === true) : null;
      const gm: any = metaDe(pai);
      if (!gm) { out.erros.push('metadata da comunidade indisponível'); return out; }
      const vistos = new Set<string>([String(avisos), String(pai)]);
      for (const it of itens(gm.joinedSubgroups)) {
        const id = String(wid(it?.id ?? it));
        if (vistos.has(id)) continue;
        vistos.add(id);
        out.joined.push({ id, nome: metaDe(id)?.subject ?? it?.subject ?? it?.name ?? id });
      }
      out.diag = [];
      const tentativas: Array<[string, () => any]> = [
        ['getUnjoinedSubgroupsMetadata', () => gm.getUnjoinedSubgroupsMetadata()],
        ['unjoinedSubgroupsQueryPromise', () => gm.unjoinedSubgroupsQueryPromise],
        ['unjoinedSubgroups', () => gm.unjoinedSubgroups],
        ['getSubgroupsMetadata', () => gm.getSubgroupsMetadata()],
      ];
      for (const [nome, fn] of tentativas) {
        if (out.unjoined.length > 0) break;
        try {
          const r = await fn();
          const lista = itens(r);
          out.diag.push({ fn: nome, ...resumo(r), itens: lista.length });
          for (const it of lista) {
            const id = String(wid(it?.id ?? it?.groupJid ?? it?.jid ?? it));
            if (vistos.has(id) || id === 'null' || !id.includes('@')) continue;
            vistos.add(id);
            out.unjoined.push({ id, nome: it?.subject ?? it?.name ?? it?.title ?? metaDe(id)?.subject ?? id });
          }
        } catch (e) { out.diag.push({ fn: nome, erro: String((e as any)?.message || e) }); }
      }
      const w: any = window as any;
      w.__lzCom = w.__lzCom || {};
      if (out.unjoined.length === 0 && !(w.__lzCom[pai] && Date.now() - w.__lzCom[pai] < 120000)) {
        w.__lzCom[pai] = Date.now();   // não repete a consulta a cada abertura da comunidade
        // Consulta interna do WhatsApp Web (a mesma que a tela da comunidade faz): preenche os grupos não participantes.
        const req: any = w.require;
        const modulo = (n: string): any => { try { return req(n); } catch (e) { return null; } };
        const comTempo = (p: any, ms: number): Promise<any> =>
          Promise.race([Promise.resolve(p), new Promise((_, rej) => setTimeout(() => rej(new Error('tempo esgotado')), ms))]);
        const nomeItem = (it: any, id: string): any => {
          try { const v = modulo('WAWebUnjoinedSubgroupMetadataGetters')?.getSubject?.(it); if (v) return v; } catch (e) { /* segue */ }
          return it?.subject ?? it?.name ?? it?.title ?? metaDe(id)?.subject ?? id;
        };
        const coletar = (lista: any[], origem: string) => {
          for (const it of lista) {
            const id = String(wid(it?.id ?? it?.groupJid ?? it?.jid ?? it));
            if (vistos.has(id) || id === 'null' || !id.endsWith('@g.us')) continue;
            vistos.add(id);
            out.unjoined.push({ id, nome: nomeItem(it, id), origem });
          }
        };
        const consultas: Array<[string, string, any[]]> = [
          ['WAWebQuerySubGroupAction', 'queryAndUpdateSubgroupsMetadata', [gm.id]],
          ['WAWebMexFetchAllSubgroupsJob', 'mexFetchAllSubgroups', [gm.id]],
          ['WAWebGroupQuerySubGroupsJob', 'querySubgroup', [gm.id]],
          ['WAWebUpdateSubgroupsCommunityAction', 'getUnjoinedSubgroups', [gm.id]],
        ];
        for (const [mod, fn, args] of consultas) {
          if (out.unjoined.length > 0) break;
          const nomeCompleto = mod + '.' + fn;
          try {
            const m = modulo(mod);
            if (!m || typeof m[fn] !== 'function') { out.diag.push({ fn: nomeCompleto, erro: 'função inexistente' }); continue; }
            const r = await comTempo(m[fn](...args), 5000);
            const lista = itens(r);
            const entrada: any = { fn: nomeCompleto, ...resumo(r), itens: lista.length };
            try { if (lista[0] != null) entrada.amostra = JSON.stringify(lista[0]).slice(0, 300); } catch (e) { /* referência circular */ }
            out.diag.push(entrada);
            // a consulta atualiza o armazenamento interno: lê de novo os não participantes
            let nao2: any[] = [];
            try { nao2 = itens(await gm.getUnjoinedSubgroupsMetadata()); } catch (e) { nao2 = []; }
            if (nao2.length === 0) nao2 = itens(gm.unjoinedSubgroups);
            coletar(nao2, 'armazenamento');
            if (out.unjoined.length === 0) coletar(lista, nomeCompleto);
          } catch (e) { out.diag.push({ fn: nomeCompleto, erro: String((e as any)?.message || e) }); }
        }
      }
      return out;
    }, `${phone}`, `${parent}`);
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({ status: 'error', message: (error as any)?.message || 'Error on community info', error: String(error) });
  }
}

export async function communityJoinWa(req: Request, res: Response) {
  const { phone } = req.body;
  if (!phone) {
    return res.status(400).json({ status: 'error', message: 'Parameter phone is required' });
  }
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(async (gid: string) => {
      const W: any = (window as any).WPP;
      const codigo = await W.group.getInviteCode(gid);
      if (!codigo) throw new Error('sem código de convite para este grupo');
      const r: any = await W.group.join(codigo);
      return { id: gid, pendente: !!(r && r.pendingApproval), resultado: r ?? null };
    }, `${phone}`);
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({ status: 'error', message: (error as any)?.message || 'Error on community join', error: String(error) });
  }
}
"""
  PATCH_FIXADAS = """
export async function pinMessage(req: Request, res: Response) {
  const { phone, messageId, pin = true, duration = 'SevenDays' } = req.body;
  if (!messageId) {
    return res.status(400).json({ status: 'error', message: 'Parameter messageId is required' });
  }
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(
      async (chatId: string, msgId: string, doPin: boolean, durNome: string) => {
        const W: any = (window as any).WPP;
        if (!W?.chat) throw new Error('WPP.chat indisponível');
        // Em builds novas do WhatsApp Web o MsgKey expõe o id serializado como "$1" em vez de "_serialized".
        const sid = (k: any): string => {
          try { return (typeof k === 'string' ? k : (k?._serialized ?? k?.$1 ?? '')) || ''; } catch (e) { return ''; }
        };
        const curto = (e: any): string => String(e?.message || e).split('\n')[0].slice(0, 80);

        // 1) Resolve a mensagem real. O id do app pode ter sufixo (_out/_in) que o WhatsApp Web não reconhece.
        const semSufixo = msgId.replace(/_(out|in)$/i, '');
        const partes = semSufixo.split('_'); // fromMe_chat_hash
        let msg: any = null;
        for (const c of [msgId, semSufixo]) {
          if (msg) break;
          try { const m = await W.chat.getMessageById(c); if (m && m.id) msg = m; } catch (e) {}
        }
        if (!msg && partes.length >= 3) {
          for (const cid of [partes[1], chatId]) {
            if (msg || !cid) continue;
            try {
              const msgs: any[] = await W.chat.getMessages(cid, { count: 300 });
              msg = (msgs || []).find((m: any) => m?.id?.id === partes[2] || sid(m?.id) === semSufixo) || null;
            } catch (e) {}
          }
        }
        if (!msg) {
          // Desafixar uma mensagem que já foi apagada: não há mais o que desafixar, a fixação some com ela.
          if (!doPin) return { pinned: false, id: semSufixo, via: 'ausente', ver: 'pinV36' };
          throw new Error('Mensagem não encontrada no WhatsApp Web: ' + msgId);
        }
        const idReal: string = sid(msg.id) || semSufixo;

        // 2) Enums do WhatsApp Web (exportados pelo wa-js em WPP.whatsapp.enums).
        const enums: any = W.whatsapp?.enums || {};
        const enumDur: any = enums.PinExpiryDurationOption?.[durNome];
        const tipoPin: any = doPin ? (enums.PIN_STATE?.PIN ?? 1) : (enums.PIN_STATE?.UNPIN ?? 2);
        const okEnum: any = enums.SendMsgResult?.OK;
        const sucesso = (via: string) => ({ pinned: doPin, id: idReal, via, ver: 'pinV36' });
        const erros: string[] = [];

        // 3) Caminho principal (assinatura nova do WhatsApp Web): sendPinInChatMsg({ msg, pinType, pinExpiryDurationOption }).
        //    O pinMsg do wa-js 4.8.2 ainda chama com argumentos soltos e quebra no getChat.
        const fnPin: any = W.whatsapp?.functions?.sendPinInChatMsg || W.whatsapp?.sendPinInChatMsg;
        if (typeof fnPin === 'function') {
          for (const d of (doPin && enumDur !== undefined ? [enumDur, undefined] : [undefined])) {
            try {
              const args: any = { msg, pinType: tipoPin };
              if (d !== undefined) args.pinExpiryDurationOption = d;
              const r: any = await fnPin(args);
              const resultado: any = r?.messageSendResult;
              if (resultado !== undefined && okEnum !== undefined && resultado !== okEnum) {
                erros.push('resultado ' + String(resultado));
                continue;
              }
              return sucesso('sendPinInChatMsg');
            } catch (e: any) {
              erros.push('sendPinInChatMsg: ' + curto(e));
            }
          }
        } else {
          erros.push('sendPinInChatMsg não existe');
        }

        // 4) Reserva: pinMsg/unpinMsg do wa-js, para quando uma versão nova dele corrigir a chamada.
        try {
          let r: any;
          if (doPin) r = enumDur !== undefined ? await W.chat.pinMsg(idReal, true, enumDur) : await W.chat.pinMsg(idReal, true);
          else r = typeof W.chat.unpinMsg === 'function' ? await W.chat.unpinMsg(idReal) : await W.chat.pinMsg(idReal, false);
          if (r !== false) return sucesso('wa-js');
          erros.push('wa-js: retornou false');
        } catch (e: any) {
          erros.push('wa-js: ' + curto(e));
        }

        throw new Error('Não foi possível ' + (doPin ? 'fixar' : 'desafixar') + '. wajs=' + String(W.version || '?') +
          ' wa=' + String((window as any).Debug?.VERSION || '?') + ' enumDur=' + (enumDur !== undefined) +
          ' PIN_STATE=' + !!enums.PIN_STATE + '. Tentativas -> ' + erros.join(' | '));
      },
      String(phone || ''),
      messageId,
      Boolean(pin),
      String(duration || 'SevenDays')
    );
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error(error);
    return res.status(500).json({ status: 'error', message: error?.message || String(error), error: String(error) });
  }
}

export async function starMessageWa(req: Request, res: Response) {
  const { phone, messageId, star = true } = req.body;
  if (!messageId) {
    return res.status(400).json({ status: 'error', message: 'Parameter messageId is required' });
  }
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(
      async (chatId: string, msgId: string, doStar: boolean) => {
        const W: any = (window as any).WPP;
        const semSufixo = msgId.replace(/_(out|in)$/i, '');
        const partes = semSufixo.split('_');
        const chatDaMsg = partes.length >= 3 ? partes[1] : chatId;
        let msg: any = null;
        for (const c of [msgId, semSufixo]) {
          try { const m = await W.chat.getMessageById(c); if (m && m.id) { msg = m; break; } } catch (e) {}
        }
        if (!msg) throw new Error('Mensagem não encontrada no WhatsApp Web: ' + msgId);
        let chatModel: any = null;
        try { chatModel = await W.chat.get(chatDaMsg); } catch (e) {}

        // A função antiga do wppconnect (sendStarMsgs) não existe mais. Procura as atuais pelo nome.
        const achar = (obj: any): [string, any][] => {
          const out: [string, any][] = [];
          try {
            for (const k of Object.keys(obj || {})) {
              if (/star/i.test(k) && typeof obj[k] === 'function') out.push([k, obj[k]]);
            }
          } catch (e) {}
          return out;
        };
        const fontes: [string, any][] = [['chat', W.chat], ['functions', W.whatsapp?.functions], ['whatsapp', W.whatsapp]];
        const tentativasEstrela: string[] = [];
        const nomes: string[] = [];
        for (const [fonte, obj] of fontes) {
          for (const [nome, fn] of achar(obj)) {
            nomes.push(fonte + '.' + nome);
            const formas: any[][] = [[chatModel, [msg], doStar], [[msg], doStar], [msg, doStar]];
            for (const args of formas) {
              try {
                const r = await fn.apply(obj, args);
                return { starred: doStar, via: fonte + '.' + nome, result: r };
              } catch (e: any) {
                tentativasEstrela.push(fonte + '.' + nome + ': ' + String(e?.message || e).split('\n')[0]);
              }
            }
          }
        }
        throw new Error('Não foi possível ' + (doStar ? 'favoritar' : 'desfavoritar') + '. Funções encontradas: ' +
          (nomes.join(', ') || 'nenhuma') + '. Tentativas -> ' + tentativasEstrela.slice(0, 6).join(' | '));
      },
      String(phone || ''),
      messageId,
      Boolean(star)
    );
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error(error);
    return res.status(500).json({ status: 'error', message: error?.message || String(error), error: String(error) });
  }
}

export async function getPinnedMessages(req: Request, res: Response) {
  const { phone } = req.params;
  const LIMITE_TEXTO_MS = 1500;
  const LIMITE_PASSO_MS = 2000;
  const LIMITE_TOTAL_MS = 6000;
  let timer: any = null;
  try {
    const page = (req.client as any).page;
    const limiteTotal = new Promise<never>((_, rejeitar) => {
      timer = setTimeout(
        () => rejeitar(new Error('Tempo esgotado (' + LIMITE_TOTAL_MS + ' ms) lendo as fixadas no WhatsApp Web')),
        LIMITE_TOTAL_MS
      );
    });
    const leitura: Promise<any> = page.evaluate(async (chatId: string, limTexto: number, limPasso: number) => {
      try {
        const W: any = (window as any).WPP;
        const diag: any = { lido: false, cobreDesde: 0 };
        const store = W?.whatsapp?.PinInChatStore;

        const ESGOTOU: any = { esgotou: true };
        const comLimite = (fn: () => any, ms: number): Promise<any> => new Promise((resolve) => {
          const t = setTimeout(() => resolve(ESGOTOU), ms);
          Promise.resolve().then(fn).then(
            (v: any) => { clearTimeout(t); resolve(v); },
            () => { clearTimeout(t); resolve(null); }
          );
        });

        const sid = (k: any): string => {
          try {
            if (!k) return '';
            if (typeof k === 'string') return k;
            return k._serialized || k.$1 || (typeof k.toString === 'function' && k.toString() !== '[object Object]' ? k.toString() : '');
          } catch (e) { return ''; }
        };

        const idsChat = new Set<string>([chatId]);
        const entry: any = await comLimite(() => W.contact?.getPnLidEntry?.(chatId), limPasso);
        if (entry && entry !== ESGOTOU) {
          if (entry.lid) idsChat.add(sid(entry.lid));
          if (entry.phoneNumber) idsChat.add(sid(entry.phoneNumber));
        }

        const attrs = (it: any): any => it?.attributes || it;
        const cidDe = (a: any): string => {
          const direto = sid(a?.chatId) || sid(a?.parentMsgKey?.remote) || sid(a?.msgKey?.remote);
          if (direto) return direto;
          const pk = sid(a?.parentMsgKey) || sid(a?.msgKey) || sid(a?.id);
          const p = pk.split('_');
          return (p.length >= 3 && p[1].indexOf('@') >= 0) ? p[1] : '';
        };
        const colecao = W?.whatsapp?.PinInChatCollection;
        const daConversa = (): any[] => {
          const achados: any[] = [];
          for (const fonte of [store, colecao]) {
            if (!fonte) continue;
            const todos: any[] = typeof fonte.getModelsArray === 'function'
              ? fonte.getModelsArray()
              : Array.isArray(fonte.models) ? fonte.models : [];
            for (const it of todos) {
              if (idsChat.has(cidDe(attrs(it))) && achados.indexOf(it) < 0) achados.push(it);
            }
          }
          return achados;
        };

        // FONTE 1: PinInChatStore em memória (com Wid para @c.us e @lid)
        let items = daConversa();
        if (items.length === 0 && store) {
          const wids: any[] = [];
          for (const cid of Array.from(idsChat)) {
            try {
              const w = W.whatsapp?.WidFactory?.createWid?.(cid);
              if (w) wids.push(w);
            } catch (e) {}
          }
          for (const w of wids) {
            if (items.length > 0) break;
            for (const [nome, arg] of [['byChatId', w], ['findQuery', { chatId: w }]] as [string, any][]) {
              if (items.length > 0 || typeof store[nome] !== 'function') continue;
              const r = await comLimite(() => store[nome](arg), limPasso);
              if (Array.isArray(r) && r.length > 0) items = r;
            }
            if (items.length === 0 && typeof store.find === 'function') await comLimite(() => store.find(w), limPasso);
            if (items.length === 0) items = daConversa();
          }
        }

        const tipoUnpin: any = W.whatsapp?.enums?.PIN_STATE?.UNPIN ?? 2;
        const paraSeg = (v: any): number => {
          const n = Number(v) || 0;
          return n > 100000000000 ? Math.floor(n / 1000) : n;
        };
        const DURACOES = [86400, 604800, 2592000];
        const segDur = (d: number): number => (DURACOES.indexOf(d / 1000) >= 0 ? d / 1000 : d);   // ms -> s
        const ROTULOS: any = {
          image: 'Imagem', video: 'Vídeo', ptt: 'Mensagem de voz', audio: 'Áudio', document: 'Documento',
          sticker: 'Figurinha', location: 'Localização', vcard: 'Contato compartilhado', poll_creation: 'Enquete'
        };

        // FONTE 2: IndexedDB (model-storage -> stores de pin-in-chat)
        const lerPinDoIndexedDB = (): Promise<{ ok: boolean, itens: any[] }> => new Promise((resolve) => {
          const tmo = setTimeout(() => resolve({ ok: false, itens: [] }), limPasso);
          const fim = (res: { ok: boolean, itens: any[] }) => { clearTimeout(tmo); resolve(res); };
          const falha = () => fim({ ok: false, itens: [] });
          try {
            const req: any = (window as any).indexedDB.open('model-storage');
            req.onupgradeneeded = () => { try { req.transaction.abort(); } catch (e) {} };
            req.onerror = falha;
            req.onsuccess = () => {
              const db: any = req.result;
              try {
                const nomes: string[] = Array.from(db.objectStoreNames as any) as string[];
                const pinNomes = nomes.filter((n: string) => /pin/i.test(n));
                if (pinNomes.length === 0) { db.close(); return falha(); }
                const pReq = (r: any): Promise<any> => new Promise((res) => { r.onsuccess = () => res(r.result); r.onerror = () => res(null); });
                (async () => {
                  const achados: any[] = [];
                  for (const nome of pinNomes) {
                    const todos: any[] = await pReq(db.transaction(nome, 'readonly').objectStore(nome).getAll()) || [];
                    for (const reg of todos) {
                      if (reg && idsChat.has(cidDe(reg))) achados.push(reg);
                    }
                  }
                  db.close();
                  fim({ ok: true, itens: achados });
                })().catch(() => { try { db.close(); } catch (e) {} falha(); });
              } catch (e) {
                try { db.close(); } catch (e2) {}
                falha();
              }
            };
          } catch (e) {
            falha();
          }
        });

        if (items.length === 0) {
          const idb = await lerPinDoIndexedDB();
          if (idb.ok) {
            items = idb.itens;
            diag.lido = true;
          }
        } else {
          diag.lido = true;
        }

        // FONTE 3 (fallback): notificações "pinned_message" no MsgStore
        const extras: any[] = [];
        if (items.length === 0 && !diag.lido) {
          try {
            const MS: any = W.whatsapp?.MsgStore;
            const ehNotif = (m: any): boolean => {
              const tp = String(attrs(m)?.type || '');
              return tp === 'pinned_message' || tp === 'pin_message';
            };
            const doChat = (m: any): boolean => {
              const a0 = attrs(m);
              return idsChat.has(sid(a0?.id?.remote)) || idsChat.has(sid(a0?.from));
            };
            const msgsDaConversa = (): any[] => {
              const todos: any[] = typeof MS?.getModelsArray === 'function' ? MS.getModelsArray() : (Array.isArray(MS?.models) ? MS.models : []);
              return todos.filter(doChat);
            };
            let doChatAgora = msgsDaConversa();
            let notifs: any[] = doChatAgora.filter(ehNotif);
            const cacheScan: any = (window as any).__litePinScan || ((window as any).__litePinScan = {});
            if (notifs.length === 0 && Date.now() - (cacheScan[chatId] || 0) > 60000) {
              cacheScan[chatId] = Date.now();
              const carregadas: any = await comLimite(() => W.chat.getMessages(chatId, { count: 100 }), limPasso);
              if (Array.isArray(carregadas)) {
                doChatAgora = msgsDaConversa();
                notifs = doChatAgora.filter(ehNotif);
                if (notifs.length === 0) notifs = carregadas.filter(ehNotif);
              }
            }
            const tMin = doChatAgora.reduce((mn: number, m: any) => {
              const tt = paraSeg(attrs(m)?.t);
              return tt > 0 && (mn === 0 || tt < mn) ? tt : mn;
            }, 0);
            const resolver = async (cands: string[]): Promise<any> => {
              for (const c of cands) {
                let m: any = null;
                try { m = MS?.get?.(c); } catch (e) {}
                if (!m) {
                  const r: any = await comLimite(() => W.chat.getMessageById(c), limTexto);
                  if (r && r !== ESGOTOU) m = r;
                }
                if (m && attrs(m)?.id) return m;
              }
              return null;
            };
            const limite30d = Math.floor(Date.now() / 1000) - 2592000;
            const porAlvo: any = {};
            let semAlvo = 0;
            for (const n of notifs) {
              const an = attrs(n);
              const tn = paraSeg(an?.t);
              if (tn > 0 && tn < limite30d) continue;
              let alvo: any = null;
              for (const kk of [n.pinParentKey, an?.pinParentKey, n.quotedMsgKey]) {
                const ik = sid(kk);
                if (!ik) continue;
                const r0: any = await resolver([ik, ik.replace(/_(out|in)$/i, '')]);
                if (r0 && sid(attrs(r0).id) !== sid(an?.id)) { alvo = r0; break; }
              }
              if (!alvo) { semAlvo++; continue; }
              const idAlvo = sid(attrs(alvo).id);
              if (!idAlvo || (porAlvo[idAlvo] && porAlvo[idAlvo].t >= tn)) continue;
              porAlvo[idAlvo] = { t: tn, tipo: an?.pinMessageType, dur: Number(an?.pinExpiryDuration) || 0 };
            }
            for (const idAlvo of Object.keys(porAlvo)) {
              const x = porAlvo[idAlvo];
              if (x.tipo !== undefined && x.tipo === tipoUnpin) continue;
              const dur = segDur(x.dur);
              const expiresAt = DURACOES.indexOf(dur) >= 0 ? x.t + dur : x.t + 604800;
              if (expiresAt > 0 && expiresAt < Math.floor(Date.now() / 1000)) continue;
              extras.push({ id: idAlvo, pinnedAt: x.t, expiresAt });
            }
            if (doChatAgora.length > 0 && semAlvo === 0) { diag.lido = true; diag.cobreDesde = tMin; }
          } catch (e) {}
        }

        // Consolida o último estado de cada mensagem
        const agoraSeg = Math.floor(Date.now() / 1000);
        const mapaAtivas: any = {};
        for (const it of items) {
          const a = attrs(it);
          const msgId = sid(a?.parentMsgKey) || sid(a?.msgKey) || sid(a?.id);
          if (!msgId) continue;
          const pinnedAt = paraSeg(a?.senderTimestampMs || a?.timestamp || a?.t);
          const prev = mapaAtivas[msgId];
          if (prev && prev.pinnedAt > pinnedAt) continue;

          const pinType = a?.pinType ?? a?.type;
          if (pinType === tipoUnpin || String(pinType).toLowerCase() === 'unpin') {
            mapaAtivas[msgId] = { unpin: true, pinnedAt };
            continue;
          }
          const dur = segDur(Number(a?.pinExpiryDuration || a?.pinExpiryTimestamp || a?.expiryTimestamp || 0));
          let expiresAt = 0;
          if (DURACOES.indexOf(dur) >= 0) expiresAt = pinnedAt > 0 ? pinnedAt + dur : 0;
          else if (dur > 0) expiresAt = paraSeg(dur);
          if (expiresAt > 0 && expiresAt < agoraSeg) continue;
          mapaAtivas[msgId] = { id: msgId, pinnedAt, expiresAt };
        }
        const ativas: any[] = Object.keys(mapaAtivas).map((k: string) => mapaAtivas[k]).filter((x: any) => !x.unpin);
        for (const x of extras) {
          if (!ativas.some((y: any) => y.id === x.id)) ativas.push(x);
        }

        const lerTexto = async (msgId: string): Promise<any> => {
          try {
            let m: any = null;
            try { m = W.whatsapp?.MsgStore?.get?.(msgId); } catch (e) {}
            if (!m) {
              m = await comLimite(() => W.chat.getMessageById(msgId), limTexto);
              if (m === ESGOTOU) return null;
            }
            if (!m) return null;
            const tipo = String(m.type || '');
            let text = '';
            if (tipo === 'revoked') text = 'Mensagem apagada';
            else if (tipo === 'chat') text = String(m.body || '');
            else if (ROTULOS[tipo]) text = ROTULOS[tipo] + (m.caption ? ': ' + String(m.caption) : '');
            else text = 'Mensagem';
            const author = String(m.senderObj?.pushname || m.senderObj?.formattedName || m.notifyName || '');
            return { text, author, fromMe: !!m.id?.fromMe };
          } catch (e) { return null; }
        };
        const textos: any[] = await Promise.all(ativas.map((x: any) => lerTexto(x.id)));

        const out: any[] = ativas.map((x: any, i: number) => {
          const t = textos[i];
          return {
            id: x.id, pinnedAt: x.pinnedAt, expiresAt: x.expiresAt,
            text: String(t?.text || '').slice(0, 200), author: String(t?.author || '').slice(0, 80), fromMe: !!t?.fromMe
          };
        });
        return JSON.stringify({ itens: out, diag });
      } catch (e) {
        return JSON.stringify({ itens: [], diag: { lido: false, erroNavegador: String(e) } });
      }
    }, phone, LIMITE_TEXTO_MS, LIMITE_PASSO_MS);
    leitura.catch(() => undefined);

    const bruto: any = await Promise.race([leitura, limiteTotal]);
    const r: any = typeof bruto === 'string' ? JSON.parse(bruto) : bruto;
    const itens: any[] = Array.isArray(r?.itens) ? r.itens : [];
    const diag: any = r?.diag || {};
    if (diag.erroNavegador) req.logger.error('[pinned-messages] ' + phone + ': ' + diag.erroNavegador);
    return res.status(200).json({ status: 'success', response: itens, diag });
  } catch (error: any) {
    const esgotou = /Tempo esgotado/.test(String(error?.message || error));
    req.logger.error(error);
    return res.status(esgotou ? 504 : 500).json({ status: 'error', message: error?.message || String(error), error: String(error) });
  } finally {
    if (timer) clearTimeout(timer);
  }
}
"""

var
  thrAtualiza: Thread[void]
  urlDownloadZ: string
  versaoAlvo: string        ## versão do release escolhido (usada se o package.json vier sem versão válida)
  pastaServidorBase: string
  trabalhoEmAndamento* {.volatile.}: bool = false   ## true durante atualização/complementos (main.nim pergunta antes de fechar)
  cancelando {.volatile.}: bool = false   ## o usuário pediu para cancelar e fechar
  pidFilho {.volatile.}: DWORD = 0        ## processo (npm/curl/npx) em execução, para poder encerrar a árvore
  faseAtual = ""
  ultimoPct = -1
  ultimaDezena = -1
  atualizacaoUnificada = false

# ==============================================================================
# Utilitários
# ==============================================================================
const
  FASE_BAIXAR = "Baixando atualização"
  FASE_INSTALAR = "Configurando o LiteZapp"

proc arqPendente(): string = getAppDir() / "atualizacao_pendente.flag"

proc gravarSeguro(caminho, conteudo: string) =
  ## Grava em arquivo temporário e troca no final: nunca deixa arquivo .ts cortado pela metade.
  writeFile(caminho & ".tmp", conteudo)
  moveFile(caminho & ".tmp", caminho)

proc ativarEnvLeve(): tuple[uvPool, nodeOpts: string] =
  ## Limita threads de I/O e heap do Node para não travar PCs fracos durante instalação/compilação.
  result = (getEnv("UV_THREADPOOL_SIZE"), getEnv("NODE_OPTIONS"))
  putEnv("PUPPETEER_SKIP_DOWNLOAD", "true")
  putEnv("PUPPETEER_SKIP_CHROMIUM_DOWNLOAD", "true")
  putEnv("HUSKY", "0")                    # "prepare: husky install" falha em pasta sem .git (ZIP do GitHub)
  putEnv("HUSKY_SKIP_INSTALL", "1")
  putEnv("npm_config_engine_strict", "false")   # engines do package.json só avisa, não bloqueia
  putEnv("UV_THREADPOOL_SIZE", "2")
  if result.nodeOpts.len == 0:
    putEnv("NODE_OPTIONS", "--max-old-space-size=512")

proc restaurarEnvLeve(prev: tuple[uvPool, nodeOpts: string]) =
  for nome in ["PUPPETEER_SKIP_DOWNLOAD", "PUPPETEER_SKIP_CHROMIUM_DOWNLOAD",
               "HUSKY", "HUSKY_SKIP_INSTALL", "npm_config_engine_strict"]:
    delEnv(nome)
  if prev.uvPool.len > 0: putEnv("UV_THREADPOOL_SIZE", prev.uvPool) else: delEnv("UV_THREADPOOL_SIZE")
  if prev.nodeOpts.len > 0: putEnv("NODE_OPTIONS", prev.nodeOpts) else: delEnv("NODE_OPTIONS")

proc reiniciarProgressoUnificado() =
  {.cast(gcsafe).}:
    faseAtual = ""
    ultimoPct = 0
    ultimaDezena = -1
    atualizacaoUnificada = true

proc reportar(fase: string, pct: int) =
  ## Atualiza a tela única ("1% - Baixando atualização do LiteZapp...") e fala na troca de etapa ou a cada 10%.
  {.cast(gcsafe).}:
    var p = clamp(pct, 0, 100)
    if atualizacaoUnificada and ultimoPct >= 0 and p < ultimoPct:
      p = ultimoPct
    let mudouFase = fase != faseAtual
    if mudouFase:
      faseAtual = fase
    if not mudouFase and p == ultimoPct: return
    ultimoPct = p
    let dezena = p div 10
    let falarAgora = mudouFase or dezena != ultimaDezena or p == 100
    ultimaDezena = dezena
    let texto = fase & " " & $p & "%"
    enviarEvento(EV_ATU_PROGRESSO, (if falarAgora: "1" else: "0") & SEP_CAMPO & $p & SEP_CAMPO & texto)

proc obterNodePortable(): tuple[node, npm: string] =
  let appDir = getAppDir()
  for cand in [appDir, appDir / "node", appDir / "nodejs"]:
    let candNode = cand / "node.exe"
    let candNpm = cand / "node_modules" / "npm" / "bin" / "npm-cli.js"
    if fileExists(candNode):
      return (candNode, if fileExists(candNpm): candNpm else: "npm")
  ("", "")

proc acharPastaServidor(): string =
  let appDir = getAppDir()
  for base in [appDir, parentDir(appDir)]:
    if base.len == 0: continue
    var cands = @[base / "wppconnect-server", base / "wppconnect-server-main"]
    try:
      for k, p in walkDir(base):
        if k == pcDir and "wppconnect" in extractFilename(p).toLowerAscii(): cands.add(p)
    except Exception: discard
    for c in cands:
      if fileExists(c / "package.json"): return c
  ""

proc prepararPath(nodeExe: string) =
  let dir = parentDir(nodeExe)
  if dir.len > 0 and dir.toLowerAscii() notin getEnv("PATH").toLowerAscii():
    putEnv("PATH", dir & ";" & getEnv("PATH"))

proc matarArvore(pid: DWORD) =
  ## Encerra o processo e tudo que ele criou (npm -> node -> scripts).
  if pid == 0: return
  try: discard execCmdEx("taskkill /PID " & $pid & " /T /F", {poUsePath, poDaemon})
  except Exception: discard

proc copiarPastaLeve(origem, destino: string) =
  if not dirExists(destino): createDir(destino)
  var copiados = 0
  for kind, path in walkDir(origem):
    if cancelando: return
    let alvo = destino / extractFilename(path)
    if kind == pcDir:
      copiarPastaLeve(path, alvo)
    elif kind == pcFile:
      copyFile(path, alvo)
      inc copiados
      if (copiados and 63) == 0: sleep(0)  # cede fatia de CPU sem o atraso de ~15ms do Sleep(1) no Windows

proc executarOculto(cmdLine, pasta, fase: string, de, ate: int, tau: float): int =
  ## Roda comando oculto em prioridade reduzida (BELOW_NORMAL) com saída descartada (NUL) para não travar PCs fracos.
  ## Retorna o código de saída (-1 = não iniciou, -2 = cancelado pelo usuário).
  if cancelando: return -2
  var sa: SECURITY_ATTRIBUTES
  sa.nLength = sizeof(sa).DWORD
  sa.bInheritHandle = TRUE
  sa.lpSecurityDescriptor = nil
  var wLog = newWideCString("NUL")
  let hLog = CreateFileW(wLog, GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE, sa.addr,
                         OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0)
  if hLog == INVALID_HANDLE_VALUE: return -1
  var si: STARTUPINFOW
  si.cb = sizeof(si).DWORD
  si.dwFlags = STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW
  si.wShowWindow = SW_HIDE
  si.hStdInput = 0
  si.hStdOutput = hLog
  si.hStdError = hLog
  var pi: PROCESS_INFORMATION
  var wCmd = newWideCString(cmdLine)
  var wDir = newWideCString(pasta)
  let ok = CreateProcessW(nil, wCmd, nil, nil, TRUE, CREATE_NO_WINDOW or BELOW_NORMAL_PRIORITY_CLASS,
                          nil, wDir, si.addr, pi.addr)
  discard CloseHandle(hLog)
  if ok == 0: return -1
  discard CloseHandle(pi.hThread)
  pidFilho = pi.dwProcessId
  let t0 = epochTime()
  reportar(fase, max(de, 1))
  while WaitForSingleObject(pi.hProcess, 250) == WAIT_TIMEOUT:
    if cancelando:
      matarArvore(pi.dwProcessId)
      discard TerminateProcess(pi.hProcess, 1)
      break
    let dt = epochTime() - t0
    reportar(fase, de + int(float(ate - de - 1) * (1.0 - exp(-dt / tau))))
  var code: DWORD = 0
  discard GetExitCodeProcess(pi.hProcess, code.addr)
  discard CloseHandle(pi.hProcess)
  pidFilho = 0
  if cancelando: return -2
  if code == 0: reportar(fase, ate)
  int(code)

proc garantirVersaoValida(pasta: string) =
  ## O npm aborta com "Invalid Version:" se o campo "version" do package.json estiver vazio/inválido
  ## (por exemplo, editado à mão para forçar atualização). Repara com a versão do release.
  let p = pasta / "package.json"
  var j = parseJson(readFile(p))
  let v = j{"version"}.getStr().strip()
  if v.len == 0 or v[0] notin Digits:
    j["version"] = %(if versaoAlvo.len > 0 and versaoAlvo[0] in Digits: versaoAlvo else: "0.0.1")
    gravarSeguro(p, j.pretty(2))

proc cancelarAtualizacaoEmAndamento*() =
  ## Chamada pela janela principal quando o usuário confirma "cancelar e fechar". Encerra o npm/curl em
  ## execução e espera (no máximo 4 s) a thread de trabalho sair. O arquivo de "atualização pendente" é
  ## mantido: na próxima abertura o programa avisa que a atualização foi interrompida e pergunta de novo.
  cancelando = true
  let pid = pidFilho
  if pid != 0: matarArvore(pid)
  let limite = epochTime() + 4.0
  while trabalhoEmAndamento and epochTime() < limite:
    sleep(50)

proc caminhoCurl(): string =
  ## curl.exe já vem no Windows 10/11 e usa o repositório de certificados do próprio Windows:
  ## não depende de cacert.pem nem de OpenSSL dentro do programa.
  let sys = getEnv("SystemRoot")
  if sys.len > 0 and fileExists(sys / "System32" / "curl.exe"): sys / "System32" / "curl.exe"
  else: "curl.exe"

proc comandoNpm(nodeExe, npmCli, args: string): string =
  if fileExists(npmCli): "\"" & nodeExe & "\" \"" & npmCli & "\" " & args
  else: "cmd.exe /d /c npm " & args

# ==============================================================================
# wa-js com a pilha de voz (ligações)
# ==============================================================================
proc versaoDe(pastaPacote: string): string =
  let p = pastaPacote / "package.json"
  if not fileExists(p): return ""
  try: result = parseJson(readFile(p)){"version"}.getStr()
  except Exception: result = ""

proc waJsSemVoz(v: string): bool =
  ## A pilha de voz nativa está no wa-js >= 4.8.4 (dist-tag rc).
  let n = v.split('-')[0].split('.')
  if n.len < 3: return false
  try: result = parseInt(n[0]) * 1_000_000 + parseInt(n[1]) * 1_000 + parseInt(n[2]) < 4_008_004
  except ValueError: result = false

proc garantirWaJsVoz(pasta: string, de = 1, ate = 100, fase = FASE_INSTALAR) =
  ## Instala @wppconnect/wa-js@rc (sem mexer no package.json) quando o do servidor é anterior à 4.8.4 e remove a cópia
  ## estável aninhada que o npm deixa dentro do wppconnect, para o servidor usar a do topo.
  if pasta.len == 0: return
  let topo = pasta / "node_modules" / "@wppconnect" / "wa-js"
  let aninhado = pasta / "node_modules" / "@wppconnect-team" / "wppconnect" / "node_modules" / "@wppconnect" / "wa-js"
  var v = versaoDe(topo)
  if v.len == 0: return
  if waJsSemVoz(v):
    let (nodeExe, npmCli) = obterNodePortable()
    if nodeExe.len == 0:
      escreverLog("WA-JS: Node.js portátil não encontrado para instalar o wa-js com voz (versão atual " & v & ").")
      return
    prepararPath(nodeExe)
    let gerirEnv = not atualizacaoUnificada
    var envPrev: tuple[uvPool, nodeOpts: string]
    if gerirEnv: envPrev = ativarEnvLeve()
    let rc = executarOculto(comandoNpm(nodeExe, npmCli, "install @wppconnect/wa-js@rc --no-save --no-audit --no-fund --no-progress --loglevel=error"),
                            pasta, fase, de, ate, 8.0)
    if gerirEnv: restaurarEnvLeve(envPrev)
    if rc != 0:
      escreverLog("WA-JS: npm install @wppconnect/wa-js@rc falhou (codigo " & $rc & "). Ligações podem não iniciar com o wa-js " & v & ".")
      return
    v = versaoDe(topo)
    if waJsSemVoz(v):
      escreverLog("WA-JS: após a instalação a versão continua " & v & "; ligações podem não iniciar.")
      return
  if dirExists(aninhado):
    try:
      removeDir(aninhado)
      escreverLog("WA-JS: cópia aninhada do wppconnect removida; o servidor usa o wa-js " & v & ".")
    except Exception:
      registrarExcecao("WA-JS: não consegui remover a cópia aninhada do wa-js")

# ==============================================================================
# Chrome portátil (baixado pelo Node portátil só se não existir nenhum Chrome)
# ==============================================================================
proc pastaChrome(): string = getAppDir() / "chrome"

proc acharChromePortatil(): string =
  if not dirExists(pastaChrome()): return ""
  try:
    for p in walkDirRec(pastaChrome()):
      if extractFilename(p).toLowerAscii() == "chrome.exe": return p
  except Exception: discard
  ""

proc chromeDoSistema(): string =
  for base in [getEnv("ProgramFiles"), getEnv("ProgramFiles(x86)"), getEnv("LOCALAPPDATA")]:
    if base.len > 0:
      let p = base / "Google" / "Chrome" / "Application" / "chrome.exe"
      if fileExists(p): return p
  ""

proc chromeInstalado(): bool = chromeDoSistema().len > 0

proc versaoChrome(exe: string): string =
  ## Versão do Chrome em uso (ex.: 131.0.6778.86): pasta com nome de versão ao lado do chrome.exe (Chrome instalado)
  ## ou "win64-<versão>" no caminho (baixado pelo @puppeteer/browsers). Vazio = não achei.
  var melhor = -1
  try:
    for k, p in walkDir(parentDir(exe)):
      if k != pcDir: continue
      let n = extractFilename(p)
      if n.len > 0 and n[0] in Digits and n.count('.') == 3:
        try:
          let major = parseInt(n.split('.')[0])
          if major > melhor:
            melhor = major
            result = n
        except ValueError: discard
  except Exception: discard
  if result.len > 0: return
  for parte in exe.split({'\\', '/'}):
    let i = parte.find('-')
    if i > 0 and i + 1 < parte.len and parte.startsWith("win") and parte[i + 1] in Digits and parte[i + 1 .. ^1].count('.') == 3:
      return parte[i + 1 .. ^1]

proc garantirChrome(de = 1, ate = 100, fase = "Preparando navegador de suporte...") =
  ## Rápido quando já existe. Se faltar, baixa por baixo dos panos e configura para o wppconnect.
  var exe = acharChromePortatil()
  if exe.len == 0 and not chromeInstalado():
    let (nodeExe, npmCli) = obterNodePortable()
    if nodeExe.len == 0:
      escreverLog("COMPLEMENTOS: Chrome ausente e Node portatil nao encontrado.")
      return
    if not atualizacaoUnificada:
      enviarEvento(EV_STATUS, "É necessário baixar alguns complementos. Aguarde.")
    prepararPath(nodeExe)
    createDir(pastaChrome())
    let npxCli = parentDir(npmCli) / "npx-cli.js"
    let args = "--yes @puppeteer/browsers install chrome@stable --path \"" & pastaChrome() & "\""
    let cmd = if fileExists(npxCli): "\"" & nodeExe & "\" \"" & npxCli & "\" " & args
              else: "cmd.exe /d /c npx " & args
    let rc = executarOculto(cmd, getAppDir(), fase, de, ate, 60.0)
    exe = acharChromePortatil()
    if cancelando: return
    if rc != 0 or exe.len == 0:
      escreverLog("COMPLEMENTOS: falha ao baixar o Chrome (codigo " & $rc & ").")
      enviarEvento(EV_STATUS, "Não foi possível baixar os complementos. Verifique a internet e abra o programa novamente.")
      return
    enviarEvento(EV_STATUS, "Complementos prontos.")
  if exe.len == 0: exe = chromeDoSistema()   # o npm não baixa mais um Chrome próprio: usa este explicitamente
  if exe.len > 0:
    putEnv("PUPPETEER_EXECUTABLE_PATH", exe)   # o servidor Node herda esta variável
    # User agent do Chrome realmente instalado (lido no config.ts via LZ_USER_AGENT); ver ajustarUserAgentWppconnect.
    let ver = versaoChrome(exe)
    if ver.len > 0:
      putEnv("LZ_USER_AGENT", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/" &
                              ver.split('.')[0] & ".0.0.0 Safari/537.36")
    else:
      delEnv("LZ_USER_AGENT")
      escreverLog("COMPLEMENTOS: não consegui ler a versão do Chrome para o user agent.")

# ==============================================================================
# User agent do wppconnect (CAUSA de as ligações não iniciarem)
# ==============================================================================
proc ajustarUserAgentWppconnect(pasta: string) =
  ## O wppconnect chama page.setUserAgent() com um Chrome antigo (102), anulando o --user-agent do config.ts, e o WhatsApp
  ## Web desativa as ligações para esse navegador. Troca o Chrome/NNN gravado na biblioteca pelo do Chrome instalado
  ## (LZ_USER_AGENT) e faz o setUserAgent enviar também os metadados (navigator.userAgentData). Idempotente; sem recompilar.
  let ua = getEnv("LZ_USER_AGENT")
  let i0 = ua.find("Chrome/")
  if pasta.len == 0 or i0 < 0: return
  var j0 = i0 + 7
  while j0 < ua.len and ua[j0] in {'0' .. '9', '.'}: inc j0
  let chromeNovo = ua[i0 ..< j0]   # ex.: Chrome/158.0.0.0
  let versaoCompleta = chromeNovo[7 .. ^1]
  let maior = versaoCompleta.split('.')[0]
  const MARCA_META_INI = "/*lz-ua-meta*/"
  const MARCA_META_FIM = "/*lz-ua-meta-fim*/"
  let meta = MARCA_META_INI & "{brands:[{brand:'Chromium',version:'" & maior & "'},{brand:'Google Chrome',version:'" & maior &
             "'},{brand:'Not.A/Brand',version:'99'}],fullVersionList:[{brand:'Chromium',version:'" & versaoCompleta &
             "'},{brand:'Google Chrome',version:'" & versaoCompleta & "'},{brand:'Not.A/Brand',version:'99.0.0.0'}]," &
             "platform:'Windows',platformVersion:'10.0.0',architecture:'x86',model:'',mobile:false,bitness:'64',wow64:false}" & MARCA_META_FIM
  let dist = pasta / "node_modules" / "@wppconnect-team" / "wppconnect" / "dist"
  if not dirExists(dist): return
  try:
    for arq in walkDirRec(dist):
      if not arq.endsWith(".js"): continue
      if getFileSize(arq) > 600_000: continue
      let txt = readFile(arq)
      var t = txt
      # 1) texto do user agent
      if "Chrome/" in t and "Safari/537.36" in t:
        var saida = ""
        var pos = 0
        while true:
          let k = t.find("Chrome/", pos)
          if k < 0: break
          var f = k + 7
          while f < t.len and t[f] in {'0' .. '9', '.'}: inc f
          saida.add t[pos ..< k]
          let velho = t[k ..< f]
          if velho != chromeNovo and f - (k + 7) >= 5: saida.add chromeNovo
          else: saida.add velho
          pos = f
        saida.add t[pos .. ^1]
        t = saida
      # 2) metadados do user agent (client hints)
      let ini = t.find(MARCA_META_INI)
      if ini >= 0:
        let fim = t.find(MARCA_META_FIM, ini)
        if fim > 0:
          let fimTotal = fim + MARCA_META_FIM.len
          if t[ini ..< fimTotal] != meta:
            t = t[0 ..< ini] & meta & t[fimTotal .. ^1]
      else:
        let k = t.find("setUserAgent(")
        if k >= 0:
          let a0 = k + "setUserAgent(".len
          let a1 = t.find(')', a0)
          if a1 > a0:
            let arg = t[a0 ..< a1]
            if '(' notin arg and ',' notin arg and arg.strip().len > 0:
              t = t[0 ..< a1] & ", " & meta & t[a1 .. ^1]
      if t != txt:
        gravarSeguro(arq, t)
        escreverLog("WPPCONNECT: user agent de " & extractFilename(arq) & " ajustado para " & chromeNovo & " (com metadados).")
  except Exception:
    registrarExcecao("WPPCONNECT: não consegui ajustar o user agent")

# ==============================================================================
# Patch das rotas nativas (presença, mensagens fixadas, arquivo local e starMessage)
# ==============================================================================
proc clonarRota(r, marcador, deRota, paraRota, deHandler, paraHandler: string): string =
  if paraRota in r: return r
  let i = r.find(marcador)
  if i < 0:
    escreverLog("PATCH NATIVO: marcador de rota não encontrado (" & marcador & " -> " & paraRota & ").")
    return r
  let ini = r.rfind("routes.", last = i)
  let fim = r.find(';', i)
  if ini < 0 or fim <= i or ';' in r[ini ..< i]:
    escreverLog("PATCH NATIVO: estrutura inesperada ao clonar rota " & paraRota & ".")
    return r
  let nova = r[ini .. fim].replace(deRota, paraRota).replace(deHandler, paraHandler)
  r[0 .. fim] & "\n" & nova & r[fim + 1 .. ^1]

proc removerRota(r, handler: string): string =
  ## Tira de routes/index.ts uma rota que um patch antigo criou e que não existe mais no controller
  ## (senão o `npm run build` falha com "Property ... does not exist").
  result = r
  while true:
    let i = result.find("DeviceController." & handler)
    if i < 0: return
    let ini = result.rfind("routes.", last = i)
    let fim = result.find(';', i)
    if ini < 0 or fim <= i or ';' in result[ini ..< i]: return
    var a = ini
    while a > 0 and result[a - 1] in {' ', '\t'}: dec a
    if a > 0 and result[a - 1] == '\n': dec a
    result = result[0 ..< a] & result[fim + 1 .. ^1]

proc inserirEmBrowserArgs(c: var string, texto: string): bool =
  ## Acrescenta `texto` no início da lista browserArgs do config.ts. false = lista não encontrada.
  const marca = "browserArgs: ["
  let i = c.find(marca)
  if i < 0: return false
  let j = i + marca.len
  c = c[0 ..< j] & texto & c[j .. ^1]
  true

proc aplicarPatchNativo(pasta: string) =
  let ctrl = pasta / "src" / "controller" / "deviceController.ts"
  let rotas = pasta / "src" / "routes" / "index.ts"
  let cfg = pasta / "src" / "config.ts"

  try:
    if dirExists(pasta / "src"):
      gravarSeguro(pasta / "src" / "lzProxy.ts", PATCH_PROXY_TS & "\n")
      gravarSeguro(pasta / "src" / "lzProgresso.ts", PATCH_PROGRESSO_TS & "\n")
      gravarSeguro(pasta / "src" / "lzChamadas.ts", PATCH_CHAMADAS_TS & "\n")
  except Exception:
    registrarExcecao("PATCH NATIVO: falha ao gravar lzProxy.ts/lzProgresso.ts/lzChamadas.ts")

  try:
    if fileExists(ctrl):
      var c = readFile(ctrl)
      # Expõe o erro real do wa-js no starMessage (evita error: {} no JSON)
      c = c.replace("message: 'Error on  start message',\n      error: error,",
                    "message: (error as any)?.message || 'Error on star message',\n      error: String(error),")
      let idx = c.find("export async function getPresenceInfo")
      if idx >= 0: c = c[0 ..< idx].strip()
      gravarSeguro(ctrl, c & "\n\n" & PATCH_PRESENCA & "\n\n" & PATCH_FIXADAS & "\n\n" & PATCH_MUTE_TS & "\n\n" & PATCH_COMUNIDADE_TS & "\n\n" & PATCH_ENVIO_LOCAL_TS & "\n\n" & PATCH_DOWNLOAD_TS &
                   "\n\n" & PATCH_CHAMADAS_CTRL_TS & "\n")
    else:
      escreverLog("PATCH NATIVO: arquivo ausente: " & ctrl)
  except Exception:
    registrarExcecao("PATCH NATIVO: falha crítica ao atualizar deviceController.ts")

  try:
    if fileExists(rotas):
      var r = readFile(rotas)
      let antes = r
      r = removerRota(r, "communityProbeWa")     # sonda temporária de versões anteriores do patch
      r = clonarRota(r, "DeviceController.getLastSeen", "last-seen", "presence-info", "getLastSeen", "getPresenceInfo")
      r = clonarRota(r, "DeviceController.getLastSeen", "last-seen", "pinned-messages", "getLastSeen", "getPinnedMessages")
      r = clonarRota(r, "DeviceController.pinChat", "pin-chat", "pin-message", "pinChat", "pinMessage")
      r = clonarRota(r, "DeviceController.pinChat", "pin-chat", "mute-chat", "pinChat", "muteChatWa")
      r = clonarRota(r, "DeviceController.pinChat", "pin-chat", "unmute-chat", "pinChat", "unmuteChatWa")
      r = clonarRota(r, "DeviceController.pinChat", "pin-chat", "community-info", "pinChat", "communityInfoWa")
      r = clonarRota(r, "DeviceController.pinChat", "pin-chat", "community-join", "pinChat", "communityJoinWa")
      r = clonarRota(r, "DeviceController.pinChat", "pin-chat", "send-local-file", "pinChat", "sendLocalFile")
      r = clonarRota(r, "DeviceController.pinChat", "pin-chat", "download-media-file", "pinChat", "downloadMediaFile")
      r = clonarRota(r, "DeviceController.starMessage", "star-message", "star-msg", "starMessage", "starMessageWa")
      for (rota, handler) in ROTAS_CHAMADA:    # call-state, call-offer, call-accept, call-end, call-mute
        r = clonarRota(r, "DeviceController.pinChat", "pin-chat", rota, "pinChat", handler)
      if r != antes: gravarSeguro(rotas, r)
      if "send-local-file" notin r:
        escreverLog("PATCH NATIVO: rota send-local-file não foi registrada em " & rotas)
      if "download-media-file" notin r:
        escreverLog("PATCH NATIVO: rota download-media-file não foi registrada em " & rotas)
      for rota in ["session/mute-chat", "session/unmute-chat", "session/community-info", "session/community-join"]:
        if rota notin r:
          escreverLog("PATCH NATIVO: rota " & rota & " (silenciar) não foi registrada em " & rotas)
      for (rota, _) in ROTAS_CHAMADA:
        if rota notin r:
          escreverLog("PATCH NATIVO: rota " & rota & " (ligações) não foi registrada em " & rotas)
    else:
      escreverLog("PATCH NATIVO: arquivo ausente: " & rotas)
  except Exception:
    registrarExcecao("PATCH NATIVO: falha crítica ao atualizar routes/index.ts")

  try:
    let idxArq = pasta / "src" / "index.ts"
    if fileExists(idxArq):
      let idxTxt = readFile(idxArq)
      if "http.requestTimeout" notin idxTxt and "const http = createServer(app);" in idxTxt:
        gravarSeguro(idxArq, idxTxt.replace("const http = createServer(app);",
          "const http = createServer(app);\n  http.requestTimeout = 0;"))
  except Exception:
    registrarExcecao("PATCH NATIVO: falha ao ajustar requestTimeout em index.ts")

  try:
    if fileExists(cfg):
      let c = readFile(cfg)
      var novoC = c
      var browserArgsOk = true
      const optNovo = "puppeteerOptions: { executablePath: process.env.PUPPETEER_EXECUTABLE_PATH || undefined, protocolTimeout: 0, defaultViewport: null }"
      const optAntigo = "puppeteerOptions: { executablePath: process.env.PUPPETEER_EXECUTABLE_PATH || undefined }"
      if "protocolTimeout" notin c:
        if optAntigo in c: novoC = c.replace(optAntigo, optNovo)
        elif "puppeteerOptions: {}" in c: novoC = c.replace("puppeteerOptions: {}", optNovo)
        elif "puppeteerOptions: {" in novoC: novoC = novoC.replace("puppeteerOptions: {", "puppeteerOptions: { protocolTimeout: 0,")
      if "defaultViewport" notin novoC and "puppeteerOptions: {" in novoC:
        novoC = novoC.replace("puppeteerOptions: {", "puppeteerOptions: { defaultViewport: null,")
      novoC = novoC.replace("level: 'silly'", "level: 'warn'")
      if "LZ_PROXY" notin novoC:
        browserArgsOk = inserirEmBrowserArgs(novoC, "\n      ...(process.env.LZ_PROXY === '1' ? ['--proxy-server=http://127.0.0.1:21471'] : []),") and browserArgsOk
      if "LZ_USER_AGENT" notin novoC:
        browserArgsOk = inserirEmBrowserArgs(novoC, "\n      ...(process.env.LZ_USER_AGENT ? ['--user-agent=' + process.env.LZ_USER_AGENT] : []),") and browserArgsOk
      if "ignoreDefaultArgs" notin novoC:
        let ip = novoC.find("puppeteerOptions: {")
        if ip >= 0:
          let jp = ip + "puppeteerOptions: {".len
          novoC = novoC[0 ..< jp] & " ignoreDefaultArgs: ['--enable-automation']," & novoC[jp .. ^1]
      if "lz-chamadas" notin novoC:
        for marca in ["'--mute-audio',", "\"--mute-audio\",", "'--mute-audio'", "\"--mute-audio\"",
                      "'--use-fake-device-for-media-stream',", "'--use-fake-device-for-media-stream'"]:
          novoC = novoC.replace(marca, "")
        var extra = "\n      // lz-chamadas: áudio e microfone das ligações"
        for a in ARGS_CHROME_CHAMADA: extra.add "\n      '" & a & "',"
        browserArgsOk = inserirEmBrowserArgs(novoC, extra) and browserArgsOk
      block janelaChrome:
        if "lz-janela" notin novoC:
          if "headless" in novoC:
            novoC = novoC.replace("headless: false", "headless: true").replace("headless: 'new'", "headless: true") & "\n// lz-janela\n"
          else:
            let io = novoC.find("createOptions: {")
            if io >= 0:
              let jo = io + "createOptions: {".len
              novoC = novoC[0 ..< jo] & "\n    headless: true, // lz-janela" & novoC[jo .. ^1]
            else:
              escreverLog("PATCH NATIVO: createOptions não encontrado em config.ts; o Chrome pode continuar com janela.")
        const feats = "CalculateNativeWinOcclusion,IntensiveWakeUpThrottling,UseEcoQoSForBackgroundProcess,OptimizationHints,AutofillServerCommunication,Translate,BackForwardCache,HardwareMediaKeyHandling"
        let idf = novoC.find("--disable-features=")
        if idf >= 0:
          let pf = idf + "--disable-features=".len
          var fimF = pf
          while fimF < novoC.len and novoC[fimF] notin {'\'', '"', '\n', '\r'}: inc fimF
          for ft in feats.split(','):
            if ft notin novoC[pf ..< fimF]:
              novoC = novoC[0 ..< pf] & ft & "," & novoC[pf .. ^1]
              fimF += ft.len + 1
        var faltam = ""
        for arg in ["--window-position=-2400,-2400", "--window-size=1000,700",
                    "--disable-renderer-accessibility", "--disable-notifications",
                    "--disable-blink-features=AutomationControlled",
                    "--disable-background-timer-throttling", "--disable-renderer-backgrounding",
                    "--disable-backgrounding-occluded-windows", "--disable-features=" & feats,
                    "--disable-ipc-flooding-protection", "--disable-hang-monitor",
                    "--disable-component-update", "--disable-breakpad",
                    "--disable-domain-reliability", "--no-default-browser-check", "--no-pings"]:
          let chave = if arg.startsWith("--disable-features="): "--disable-features=" else: arg
          if chave notin novoC: faltam.add "\n      '" & arg & "',"
        if faltam.len > 0: browserArgsOk = inserirEmBrowserArgs(novoC, faltam) and browserArgsOk
        # Mantém isolamento de origem (crossOriginIsolated) exigido pelo VoIP do WhatsApp Web.
        for tirar in ["'--disable-web-security',", "\"--disable-web-security\",", "'--disable-web-security'", "\"--disable-web-security\"",
                      "'--disable-site-isolation-trials',", "'--disable-site-isolation-trials'",
                      "'--allow-running-insecure-content',", "'--allow-running-insecure-content'"]:
          novoC = novoC.replace(tirar, "")
        novoC = novoC.replace("IsolateOrigins,", "").replace(",IsolateOrigins", "").replace("site-per-process,", "").replace(",site-per-process", "")
      block semJanelaComAudio:
        if "lz-mudo" notin novoC:
          if "headless: false" in novoC:
            novoC = novoC.replace("headless: false", "headless: true")
          elif "headless: true" notin novoC:
            let ih = novoC.find("createOptions: {")
            if ih >= 0:
              let jh = ih + "createOptions: {".len
              novoC = novoC[0 ..< jh] & "\n    headless: true," & novoC[jh .. ^1]
            else:
              escreverLog("PATCH NATIVO: createOptions não encontrado em config.ts; headless não foi ativado.")
          let semMudo = "ignoreDefaultArgs: ['--enable-automation', '--mute-audio']"
          if semMudo notin novoC:
            let antigoIda = "ignoreDefaultArgs: ['--enable-automation']"
            if antigoIda in novoC:
              novoC = novoC.replace(antigoIda, semMudo)
            elif "ignoreDefaultArgs" in novoC:
              escreverLog("PATCH NATIVO: ignoreDefaultArgs com formato desconhecido em config.ts; o --mute-audio do headless não foi retirado.")
            elif "puppeteerOptions: {" in novoC:
              novoC = novoC.replace("puppeteerOptions: {", "puppeteerOptions: { " & semMudo & ",")
            else:
              let io = novoC.find("createOptions: {")
              if io >= 0:
                let jo = io + "createOptions: {".len
                novoC = novoC[0 ..< jo] & "\n    puppeteerOptions: { " & semMudo & " }," & novoC[jo .. ^1]
              else:
                escreverLog("PATCH NATIVO: createOptions não encontrado em config.ts; o --mute-audio do headless não foi retirado.")
          if semMudo in novoC:
            novoC = novoC & "\n// lz-mudo\n"
      if not browserArgsOk:
        escreverLog("PATCH NATIVO: browserArgs não encontrado em config.ts; user agent, áudio e janela das ligações não foram aplicados.")
      if novoC != c:
        gravarSeguro(cfg, novoC)
    else:
      escreverLog("PATCH NATIVO: arquivo ausente: " & cfg)
  except Exception:
    registrarExcecao("PATCH NATIVO: falha crítica ao atualizar config.ts")

  try:
    let brw = pasta / "node_modules" / "@wppconnect-team" / "wppconnect" / "dist" / "controllers" / "browser.js"
    if fileExists(brw):
      let b = readFile(brw)
      if "await page.bringToFront()" in b:
        let nb = b.replace("await page.bringToFront().catch(() => null);", "/* lz-sem-foco */")
                  .replace("await page.bringToFront();", "/* lz-sem-foco */")
        if nb != b: gravarSeguro(brw, nb)
  except Exception:
    registrarExcecao("PATCH NATIVO: falha ao remover bringToFront em browser.js")

  try:
    let csu = pasta / "src" / "util" / "createSessionUtil.ts"
    if fileExists(csu):
      let t = readFile(csu)
      if "lz-mudo2" notin t:
        const mergeBase = "puppeteerOptions = { ...(req.serverOptions.createOptions.puppeteerOptions || {}),"
        var novoT = t
        if "puppeteerOptions = { ...({ ignoreDefaultArgs: ['--enable-automation', '--mute-audio'] } as any)," in t:
          novoT = t.replace("puppeteerOptions = { ...({ ignoreDefaultArgs: ['--enable-automation', '--mute-audio'] } as any),",
            mergeBase & " ...({ ignoreDefaultArgs: ['--enable-automation', '--mute-audio'] } as any),")
        elif "puppeteerOptions = {" in t:
          novoT = t.replace("puppeteerOptions = {",
            mergeBase & " ...({ ignoreDefaultArgs: ['--enable-automation', '--mute-audio'] } as any),")
        if novoT != t:
          gravarSeguro(csu, novoT & "\n// lz-mudo2\n")
        else:
          escreverLog("PATCH NATIVO: atribuição 'puppeteerOptions = {' não encontrada em " & csu & "; o --mute-audio pode permanecer ativo.")
    else:
      escreverLog("PATCH NATIVO: arquivo ausente: " & csu)
  except Exception:
    registrarExcecao("PATCH NATIVO: falha crítica ao atualizar createSessionUtil.ts")

# ==============================================================================
# Thread de atualização: Baixando -> Configurando -> Compilando API
# ==============================================================================
proc threadProcessoAtualizacao() {.thread, gcsafe.} =
  {.cast(gcsafe).}:
    discard SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL)
    reiniciarProgressoUnificado()
    var envPrev = (uvPool: getEnv("UV_THREADPOOL_SIZE"), nodeOpts: getEnv("NODE_OPTIONS"))
    var envAtivo = false
    try:
      let (nodeExe, npmCli) = obterNodePortable()
      if nodeExe.len == 0:
        escreverLog("ATUALIZADOR: Erro - Node.js portátil não encontrado.")
        enviarEvento(EV_STATUS, "Erro: componente auxiliar não encontrado ao lado do programa.")
        sleep(3000)
        return
      prepararPath(nodeExe)

      let zipTemp = getAppDir() / "wpp_update.zip"
      let tempExtract = getAppDir() / "wpp_temp_extract"

      writeFile(arqPendente(), urlDownloadZ)

      reportar(FASE_BAIXAR, 1)
      try: removeFile(zipTemp)
      except Exception: discard
      let cmdBaixar = "\"" & caminhoCurl() & "\" -L -f -s --connect-timeout 20 --retry 2 -A Acessivel-Updater -o \"" &
                      zipTemp & "\" \"" & urlDownloadZ & "\""
      let rcBaixar = executarOculto(cmdBaixar, getAppDir(), FASE_BAIXAR, 1, 35, 6.0)
      if cancelando: return
      if rcBaixar != 0 or not fileExists(zipTemp):
        raise newException(IOError, "falha ao baixar a atualização (codigo " & $rcBaixar & ")")

      reportar(FASE_INSTALAR, 36)
      if dirExists(tempExtract): removeDir(tempExtract)
      createDir(tempExtract)
      let extrairCmd = "tar -xf \"" & zipTemp & "\" -C \"" & tempExtract & "\""
      if executarOculto(extrairCmd, getAppDir(), FASE_INSTALAR, 36, 44, 3.0) != 0:
        if cancelando: return
        raise newException(IOError, "falha ao extrair o ZIP")
      var pastaExtraida = ""
      for kind, path in walkDir(tempExtract):
        if kind == pcDir:
          pastaExtraida = path
          break
      if pastaExtraida.len == 0 or not fileExists(pastaExtraida / "package.json"):
        raise newException(IOError, "o pacote baixado está incompleto")
      copiarPastaLeve(pastaExtraida, pastaServidorBase)
      if cancelando: return
      copyFile(pastaExtraida / "package.json", pastaServidorBase / "package.json")
      garantirVersaoValida(pastaServidorBase)
      reportar(FASE_INSTALAR, 49)
      aplicarPatchNativo(pastaServidorBase)
      reportar(FASE_INSTALAR, 52)

      if cancelando: return
      envPrev = ativarEnvLeve()
      envAtivo = true

      var rc = executarOculto(comandoNpm(nodeExe, npmCli, "install --prefer-offline --no-audit --no-fund --no-progress --loglevel=error"),
                              pastaServidorBase, FASE_INSTALAR, 53, 78, 20.0)
      if cancelando: return
      if rc != 0: raise newException(IOError, "npm install falhou (codigo " & $rc & ")")
      garantirWaJsVoz(pastaServidorBase, 79, 85, FASE_INSTALAR)
      ajustarUserAgentWppconnect(pastaServidorBase)
      if cancelando: return

      rc = executarOculto(comandoNpm(nodeExe, npmCli, "run build"), pastaServidorBase,
                          FASE_INSTALAR, 86, 96, 8.0)
      if cancelando: return
      if rc != 0: raise newException(IOError, "npm run build falhou (codigo " & $rc & ")")

      try:
        removeFile(zipTemp)
        removeDir(tempExtract)
      except Exception: discard
      removeFile(arqPendente())

      garantirChrome(97, 99, FASE_INSTALAR)
      if cancelando: return

      reportar("Atualização concluída", 100)
      sleep(200)
    except Exception:
      if not cancelando:
        registrarExcecao("Atualizador: erro fatal durante a atualização")
        enviarEvento(EV_STATUS, "Não foi possível concluir a atualização agora. Tentaremos novamente na próxima abertura.")
        sleep(2500)
    finally:
      atualizacaoUnificada = false
      if envAtivo: restaurarEnvLeve(envPrev)
      trabalhoEmAndamento = false
      if not cancelando:
        enviarComando(CMD_INICIAR)   # retoma o aplicativo e abre as conversas imediatamente

# ==============================================================================
# Funções públicas para o main.nim
# ==============================================================================
proc verificarAtualizacao*(hPai: HWND): bool {.thread, gcsafe.} =
  ## true = o usuário aceitou e a atualização foi iniciada (ela reenvia CMD_INICIAR ao terminar).
  result = false
  {.cast(gcsafe).}:
    pastaServidorBase = acharPastaServidor()
    if pastaServidorBase.len == 0:
      return

    try:
      let pkg = parseJson(readFile(pastaServidorBase / "package.json"))
      let versaoLocal = pkg{"version"}.getStr()

      let (saidaApi, rcApi) = execCmdEx("\"" & caminhoCurl() & "\" -L -f -s --connect-timeout 5 -m 10 -A Acessivel-Updater \"" &
                                        URL_RELEASE_API & "\"", {poUsePath, poDaemon})
      if rcApi != 0: return   # sem internet: segue sem atualizar
      let jsonResp = parseJson(saidaApi)
      var versaoOnline = jsonResp{"tag_name"}.getStr()
      if versaoOnline.len > 0 and versaoOnline[0] in {'v', 'V'}: versaoOnline = versaoOnline[1 .. ^1]

      let pendente = fileExists(arqPendente())   # a última atualização foi interrompida
      if versaoOnline.len > 0 and (pendente or versaoOnline != versaoLocal):
        urlDownloadZ = jsonResp{"zipball_url"}.getStr()
        versaoAlvo = versaoOnline

        let msg = if pendente:
                    "A última atualização da API do WhatsApp não foi concluída.\n\nDeseja tentar novamente agora?"
                  else:
                    "É necessário atualizar a API do WhatsApp para manter a funcionalidade.\n\n" &
                    "Versão atual: " & versaoLocal & "\nNova versão: " & versaoOnline & "\n\n" &
                    "Deseja baixar e atualizar agora?"

        # A voz (COM) só pode ser usada pela thread principal: o evento faz a GUI falar.
        enviarEvento(EV_PROGRESSO, "Atualização disponível. Versão " & versaoOnline &
                     ". Pressione Enter no botão sim para atualizar.")

        if MessageBoxW(hPai, newWideCString(msg), "Atualização Disponível", MB_YESNO or MB_ICONQUESTION) == IDYES:
          trabalhoEmAndamento = true   # a partir daqui a janela não pode ser fechada
          reiniciarProgressoUnificado()
          enviarEvento(EV_ATU_PROGRESSO, "1" & SEP_CAMPO & "0" & SEP_CAMPO & "Aguarde, preparando atualização...")
          enviarComando(CMD_INICIAR_ATUALIZACAO)   # wppapi derruba o node e avisa a GUI
          result = true
    except Exception:
      discard      # sem internet ou arquivo ilegível: segue sem atualizar

proc patchCompilado(pasta: string): bool =
  ## true se o patch está no .ts e também no dist compilado (um build que falhou deixa o dist sem as rotas).
  let ctrl = pasta / "src" / "controller" / "deviceController.ts"
  let cfg = pasta / "src" / "config.ts"
  let distCtrl = pasta / "dist" / "controller" / "deviceController.js"
  let distProg = pasta / "dist" / "lzProgresso.js"
  let distChamadas = pasta / "dist" / "lzChamadas.js"
  if not (fileExists(ctrl) and fileExists(cfg) and fileExists(distCtrl) and fileExists(distProg) and
          fileExists(pasta / "dist" / "lzProxy.js") and fileExists(distChamadas)): return false
  let js = readFile(distCtrl)
  let cfgTxt = readFile(cfg)
  let brw = pasta / "node_modules" / "@wppconnect-team" / "wppconnect" / "dist" / "controllers" / "browser.js"
  MARCA_PATCH in readFile(ctrl) and MARCA_PATCH in js and "getPinnedMessages" in js and
    "sendLocalFile" in js and "downloadMediaFile" in js and "muteChatWa" in js and "unmuteChatWa" in js and "communityInfoWa" in js and "communityJoinWa" in js and "lzComunidadeC6" in js and
    MARCA_MIDIA in readFile(distProg) and "LZ_PROXY" in cfgTxt and "LZ_USER_AGENT" in cfgTxt and
    MARCA_CHAMADAS in readFile(distChamadas) and "callOffer" in js and "callMute" in js and
    "lz-janela" in cfgTxt and "lz-mudo" in cfgTxt and "protocolTimeout" in cfgTxt and "IntensiveWakeUpThrottling" in cfgTxt and
    "--disable-renderer-accessibility" in cfgTxt and "--window-position=-2400,-2400" in cfgTxt and
    "--disable-web-security" notin cfgTxt and "--disable-site-isolation-trials" notin cfgTxt and
    (not fileExists(brw) or "await page.bringToFront()" notin readFile(brw))

proc garantirPatchLocal() =
  let pasta = acharPastaServidor()
  if pasta.len == 0: return
  if not fileExists(pasta / "src" / "controller" / "deviceController.ts"): return
  if patchCompilado(pasta): return
  let (nodeExe, npmCli) = obterNodePortable()
  if nodeExe.len == 0:
    escreverLog("PATCH LOCAL: Node.js portátil não encontrado para compilar o patch " & MARCA_PATCH & ".")
    return
  trabalhoEmAndamento = true
  let envPrev = ativarEnvLeve()
  try:
    prepararPath(nodeExe)
    aplicarPatchNativo(pasta)
    let rc = executarOculto(comandoNpm(nodeExe, npmCli, "run build"), pasta, FASE_INSTALAR, 1, 100, 8.0)
    if rc != 0:
      escreverLog("PATCH LOCAL: npm run build falhou (codigo " & $rc & "). Rode 'npm run build' na pasta do wppconnect-server para ver o erro de TypeScript.")
  except Exception:
    registrarExcecao("Patch local: erro ao recompilar API")
  finally:
    restaurarEnvLeve(envPrev)
    trabalhoEmAndamento = false

proc prepararEAtualizar*(hPai: HWND) {.thread, gcsafe.} =
  ## Thread de abertura: garante o Chrome, confere atualização e só depois inicia o servidor.
  {.cast(gcsafe).}:
    trabalhoEmAndamento = true
    try: garantirChrome()
    except Exception: registrarExcecao("Complementos: erro ao preparar o Chrome")
    trabalhoEmAndamento = false
    if cancelando: return   # o usuário cancelou e está fechando o programa
    # A verificação vem ANTES de iniciar o servidor: assim, ao aceitar, não há node.exe/Chromium rodando
    # segurando arquivos, e o diálogo não disputa a janela com a tela de login/QR.
    if verificarAtualizacao(hPai): return   # aceitou: ao terminar a atualização, ela envia CMD_INICIAR
    trabalhoEmAndamento = true
    try: garantirWaJsVoz(acharPastaServidor())
    except Exception: registrarExcecao("WA-JS: erro ao garantir o wa-js com voz")
    try: ajustarUserAgentWppconnect(acharPastaServidor())
    except Exception: registrarExcecao("WPPCONNECT: erro ao ajustar o user agent")
    trabalhoEmAndamento = false
    if cancelando: return
    garantirPatchLocal()
    if cancelando: return
    enviarComando(CMD_INICIAR)              # recusou, sem atualização ou sem internet: inicia normalmente

proc iniciarJanelaEProcesso*() =
  ## Chamada pelo main.nim quando o wppapi avisa que o servidor já foi derrubado.
  ## O progresso aparece no próprio texto da tela principal (sem janela extra).
  if cancelando:
    trabalhoEmAndamento = false
    return
  createThread(thrAtualiza, threadProcessoAtualizacao)