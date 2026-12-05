## Patch durável da lista de bloqueio: reaplicado pelo atualizador após instalação e atualização do WPPConnect.
const
  MARCA_BLOQUEIO* = "lzBlocklistV3"
  PATCH_BLOQUEIO_TS* = """
export const LZ_BLOCKLIST_VER = 'lzBlocklistV3';

function lzBlocklistContactId(phone: unknown): string | null {
  const digits = String(phone ?? '').split('@')[0].replace(/\D/g, '');
  if (digits.length < 8 || digits.length > 15) return null;
  return `${digits}@c.us`;
}

export async function getBlockListLz(req: Request, res: Response) {
  try {
    const response = await req.client.getBlockList();
    if (!Array.isArray(response)) throw new Error('Lista de bloqueio inválida');
    const blocked = response.map((contact: any) => ({
      phone: String(contact || '').split('@')[0],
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

async function lzChangeBlocklist(req: Request, res: Response, block: boolean) {
  const contactId = lzBlocklistContactId(req.body?.phone);
  if (!contactId) {
    return res.status(400).json({
      status: 'error',
      message: 'A valid contact phone number is required',
    });
  }
  try {
    if (block) {
      // Current WhatsApp Web may key the existing conversation by LID.
      // Blocking only the PN then fails with "pn contact ... without a chat".
      let targetId = String(req.body?.id || '');
      if (!/^\d+@lid$/.test(targetId)) {
        targetId = '';
        const page = (req.client as any)?.page;
        if (page) {
          targetId = await page.evaluate(async (phone: string) => {
            const W: any = (window as any).WPP;
            const entry = await W?.contact?.getPnLidEntry?.(phone);
            return String(entry?.lid?._serialized || '');
          }, contactId);
        }
      }
      const idToBlock = /^\d+@lid$/.test(targetId) ? targetId : contactId;
      req.logger.info(`[blocklist] blocking ${contactId} using chat identity ${idToBlock}`);
      await req.client.blockContact(idToBlock);
    }
    else await req.client.unblockContact(contactId);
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
