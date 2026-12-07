## Patch durável da lista de bloqueio: reaplicado pelo atualizador após instalação e atualização do WPPConnect.
const
  MARCA_BLOQUEIO* = "lzBlocklistV4"
  PATCH_BLOQUEIO_TS* = """
export const LZ_BLOCKLIST_VER = 'lzBlocklistV4';

function lzBlocklistContactId(phone: unknown): string | null {
  const digits = String(phone ?? '').split('@')[0].replace(/\D/g, '');
  if (digits.length < 8 || digits.length > 15) return null;
  return `${digits}@c.us`;
}

// O WhatsApp atual guarda muitos bloqueios pelo LID (identificador interno), não pelo número.
// Cada id é resolvido para o par número/LID, para o app reconhecer o contato pelos dois.
async function lzBlocklistPares(req: Request, ids: string[]): Promise<any[]> {
  const page = (req.client as any)?.page;
  if (!page) return ids.map((id) => ({ id, pn: '', lid: '' }));
  return page.evaluate(async (lista: string[]) => {
    const W: any = (window as any).WPP;
    const out: any[] = [];
    for (const id of lista) {
      let pn = id.endsWith('@c.us') ? id : '';
      let lid = id.endsWith('@lid') ? id : '';
      try {
        const e: any = await W?.contact?.getPnLidEntry?.(id);
        if (!pn) pn = String(e?.phoneNumber?._serialized || '');
        if (!lid) lid = String(e?.lid?._serialized || '');
      } catch (err) {}
      out.push({ id, pn, lid });
    }
    return out;
  }, ids);
}

async function lzBlocklistIds(req: Request): Promise<string[]> {
  const response = await req.client.getBlockList();
  if (!Array.isArray(response)) throw new Error('Lista de bloqueio inválida');
  return response
    .map((c: any) => String(c?._serialized || c || ''))
    .filter((c: string) => c.length > 0);
}

export async function getBlockListLz(req: Request, res: Response) {
  try {
    const pares = await lzBlocklistPares(req, await lzBlocklistIds(req));
    const blocked = pares.map((p: any) => ({
      phone: String(p.pn || p.id).split('@')[0],
      lid: String(p.lid || '').split('@')[0],
      id: p.id,
    }));
    return res.status(200).json({ status: 'success', response: blocked });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: 'Error retrieving blocked contact list',
      error: String(error),
    });
  }
}

async function lzBlocklistLid(req: Request, contactId: string): Promise<string> {
  const doCorpo = String(req.body?.id || '');
  if (/^\d+@lid$/.test(doCorpo)) return doCorpo;
  const page = (req.client as any)?.page;
  if (!page) return '';
  const lid = await page.evaluate(async (phone: string) => {
    const W: any = (window as any).WPP;
    const entry = await W?.contact?.getPnLidEntry?.(phone);
    return String(entry?.lid?._serialized || '');
  }, contactId);
  return /^\d+@lid$/.test(lid) ? lid : '';
}

async function lzChangeBlocklist(req: Request, res: Response, block: boolean) {
  const contactId = lzBlocklistContactId(req.body?.phone);
  if (!contactId) {
    return res.status(400).json({
      status: 'error',
      message: 'A valid contact phone number is required',
    });
  }
  try {
    const lid = await lzBlocklistLid(req, contactId);
    if (block) {
      // Bloquear só pelo número falha com "pn contact ... without a chat" quando a conversa é por LID.
      const idToBlock = lid || contactId;
      req.logger.info(`[blocklist] blocking ${contactId} using chat identity ${idToBlock}`);
      await req.client.blockContact(idToBlock);
    } else {
      // Desbloqueia o que estiver na lista: o número, o LID ou os dois (bloqueio feito no celular).
      const atuais = new Set(await lzBlocklistIds(req));
      let alvos = [contactId, lid].filter((x) => x && atuais.has(x));
      if (!alvos.length) alvos = [lid, contactId].filter((x) => !!x);
      let ok = 0;
      let ultimoErro: any = null;
      for (const alvo of alvos) {
        try {
          await req.client.unblockContact(alvo);
          ok++;
        } catch (err) {
          ultimoErro = err;
        }
      }
      if (!ok && ultimoErro) throw ultimoErro;
    }
    return res.status(200).json({
      status: 'success',
      response: { message: block ? 'Contact blocked' : 'Contact unblocked' },
    });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: block ? 'Error on block contact' : 'Error on unblock contact',
      error: String(error),
    });
  }
}

export async function blockContactLz(req: Request, res: Response) {
  return lzChangeBlocklist(req, res, true);
}

export async function unblockContactLz(req: Request, res: Response) {
  return lzChangeBlocklist(req, res, false);
}
"""

  PATCH_ULTIMAS_MENSAGENS_TS* = """
export async function getChatsLastMessagesLz(req: Request, res: Response) {
  const page = (req.client as any)?.page;
  if (!page) {
    return res.status(500).json({
      status: 'error',
      message: 'Página do WhatsApp Web indisponível',
    });
  }
  try {
    const response = await page.evaluate(async () => {
      const W: any = (window as any).WPP;
      const out: any[] = [];
      if (!W?.chat) return out;
      const chats = (await W.chat.list({ count: 200 })) || [];
      for (const chat of chats) {
        const id = chat?.id?._serialized || chat?.id;
        if (!id) continue;
        let message: any = null;
        try {
          message =
            typeof chat?.getPreviewMessage === 'function'
              ? chat.getPreviewMessage()
              : chat?.previewMessage;
        } catch (e) {}
        if (!message) {
          try {
            message = chat?.msgs?.last?.();
          } catch (e) {}
        }
        if (!message) continue;
        out.push({
          id: String(id),
          body: String(message.body || ''),
          caption: String(message.caption || ''),
          type: String(message.type || ''),
          mimetype: String(message.mimetype || ''),
          fromMe: !!message.id?.fromMe,
          ack: message.ack ?? null,
          duration: Number(message.duration || 0),
          sender: String(
            message.id?.fromMe
              ? ''
              : message.notifyName ||
                  message.senderObj?.pushname ||
                  message.senderObj?.formattedName ||
                  message.senderObj?.name ||
                  ''
          ),
          senderId: String(
            message.id?.fromMe ? '' : message.author?._serialized || message.author || ''
          ),
        });
      }
      return out;
    });
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: 'Error on get chats last messages',
      error: String(error),
    });
  }
}
"""
